// Edge Function: stripe-webhook
// Red de seguridad del pago: Stripe avisa aquí aunque la app se cierre o el
// cliente nunca llegue a llamar a confirm-payment.
//
// Secrets requeridos: STRIPE_SECRET_KEY y STRIPE_WEBHOOK_SECRET (whsec_...).
// Esta función debe desplegarse con verify_jwt = false: Stripe no manda un
// JWT de Supabase, así que se autentica con la firma Stripe-Signature.

import { createClient } from 'npm:@supabase/supabase-js@2.119.2'

// Ventana anti-replay: se rechazan eventos con más de 5 minutos de antigüedad.
const TOLERANCIA_SEGUNDOS = 300

function hex(buf: ArrayBuffer): string {
  return [...new Uint8Array(buf)].map((b) => b.toString(16).padStart(2, '0')).join('')
}

/** Verifica la firma HMAC-SHA256 que Stripe manda en el header Stripe-Signature. */
async function firmaValida(payload: string, header: string, secreto: string): Promise<boolean> {
  const partes = new Map(
    header
      .split(',')
      .map((p) => p.split('='))
      .filter((p) => p.length === 2) as [string, string][],
  )
  const t = Number(partes.get('t'))
  const v1 = partes.get('v1') ?? ''
  if (!Number.isFinite(t) || Math.abs(Date.now() / 1000 - t) > TOLERANCIA_SEGUNDOS) return false

  const key = await crypto.subtle.importKey(
    'raw',
    new TextEncoder().encode(secreto),
    { name: 'HMAC', hash: 'SHA-256' },
    false,
    ['sign'],
  )
  const esperado = hex(
    await crypto.subtle.sign('HMAC', key, new TextEncoder().encode(`${t}.${payload}`)),
  )

  // Comparación en tiempo constante.
  if (v1.length !== esperado.length) return false
  let diff = 0
  for (let i = 0; i < v1.length; i++) diff |= v1.charCodeAt(i) ^ esperado.charCodeAt(i)
  return diff === 0
}

Deno.serve(async (req) => {
  if (req.method !== 'POST') return new Response('Método no permitido', { status: 405 })

  const secreto = Deno.env.get('STRIPE_WEBHOOK_SECRET')
  const stripeKey = Deno.env.get('STRIPE_SECRET_KEY')
  if (!secreto || !stripeKey) {
    console.error('Faltan STRIPE_WEBHOOK_SECRET o STRIPE_SECRET_KEY')
    return new Response('Configuración incompleta', { status: 500 })
  }

  // La firma se calcula sobre los bytes crudos: hay que leer text(), no json().
  const payload = await req.text()
  const header = req.headers.get('stripe-signature') ?? ''
  if (!(await firmaValida(payload, header, secreto))) {
    return new Response('Firma inválida', { status: 400 })
  }

  const admin = createClient(
    Deno.env.get('SUPABASE_URL')!,
    Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!,
  )

  try {
    const event = JSON.parse(payload)

    // Solo interesa el cobro completado. Cualquier otro evento se ignora con 200
    // para que Stripe no lo reintente.
    if (event.type !== 'payment_intent.succeeded') return new Response('ok')

    const pi = event.data.object

    // Se busca por el id del cobro (columna única), no por el metadata que
    // pudiera venir manipulado.
    const { data: pedido, error } = await admin
      .from('orders')
      .select('id, status, total, currency')
      .eq('stripe_payment_intent_id', pi.id)
      .maybeSingle()
    if (error) throw error
    if (!pedido) {
      console.warn('Webhook sin pedido asociado', pi.id)
      return new Response('ok')
    }

    // Idempotente: si confirm-payment ya lo marcó, no se hace nada.
    if (pedido.status === 'paid') return new Response('ok')

    if (pi.metadata?.order_id && pi.metadata.order_id !== pedido.id) {
      console.error('metadata.order_id no coincide con el pedido del cobro', {
        payment_intent: pi.id,
        metadata_order_id: pi.metadata.order_id,
        pedido: pedido.id,
      })
      return new Response('ok')
    }

    const esperado = Math.round(Number(pedido.total) * 100)
    if (pi.amount_received !== esperado || pi.currency !== pedido.currency) {
      console.error('El monto cobrado no coincide con el pedido', {
        pedido: pedido.id,
        esperado,
        recibido: pi.amount_received,
        moneda_recibida: pi.currency,
        moneda_pedido: pedido.currency,
      })
      // Error permanente: reintentar no lo arregla. Queda para revisión manual.
      return new Response('ok')
    }

    // El evento trae latest_charge sin expandir; se pide el recibo a Stripe.
    const detalle = await fetch(
      `https://api.stripe.com/v1/payment_intents/${pi.id}?expand[]=latest_charge`,
      { headers: { Authorization: `Bearer ${stripeKey}` } },
    ).then((r) => r.json())

    const { error: updateError } = await admin
      .from('orders')
      .update({
        status: 'paid',
        paid_at: new Date(pi.created * 1000).toISOString(),
        receipt_url: detalle?.latest_charge?.receipt_url ?? null,
      })
      .eq('id', pedido.id)
      .eq('status', 'pending')
    if (updateError) throw updateError

    return new Response('ok')
  } catch (e) {
    // 500 = Stripe reintenta (hasta 3 días). El proceso es idempotente.
    console.error('Error procesando el webhook', e)
    return new Response('Error interno', { status: 500 })
  }
})
