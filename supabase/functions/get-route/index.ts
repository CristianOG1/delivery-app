// Edge Function: get-route
// Devuelve la ruta real por calles entre dos puntos usando el servidor público
// de OSRM (sin API key de pago). Si OSRM falla o tarda, devuelve una línea
// recta (Haversine) con is_fallback: true para que el mapa nunca se rompa.
//
// Secrets requeridos: ninguno (SUPABASE_URL y SUPABASE_SERVICE_ROLE_KEY los
// inyecta Supabase; se usan solo para validar la sesión del usuario).

import { createClient } from 'npm:@supabase/supabase-js@2.119.2'

const corsHeaders = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
}

function json(body: unknown, status = 200) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, 'Content-Type': 'application/json' },
  })
}

function haversineKm(lat1: number, lng1: number, lat2: number, lng2: number): number {
  const R = 6371
  const toRad = (x: number) => (x * Math.PI) / 180
  const dLat = toRad(lat2 - lat1)
  const dLng = toRad(lng2 - lng1)
  const a =
    Math.sin(dLat / 2) ** 2 +
    Math.cos(toRad(lat1)) * Math.cos(toRad(lat2)) * Math.sin(dLng / 2) ** 2
  return R * 2 * Math.atan2(Math.sqrt(a), Math.sqrt(1 - a))
}

function fallback(lat1: number, lng1: number, lat2: number, lng2: number) {
  const km = haversineKm(lat1, lng1, lat2, lng2)
  return {
    points: [{ lat: lat1, lng: lng1 }, { lat: lat2, lng: lng2 }],
    distance_km: Math.round(km * 100) / 100,
    duration_min: Math.max(1, Math.round((km / 30) * 60)),
    is_fallback: true,
  }
}

Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: corsHeaders })

  try {
    const admin = createClient(
      Deno.env.get('SUPABASE_URL')!,
      Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!,
    )

    const token = (req.headers.get('Authorization') ?? '').replace('Bearer ', '')
    const { data: userData, error: userError } = await admin.auth.getUser(token)
    if (userError || !userData.user) return json({ error: 'Debes iniciar sesión.' }, 401)

    const body = await req.json()
    const oLat = Number(body?.origin_lat)
    const oLng = Number(body?.origin_lng)
    const dLat = Number(body?.dest_lat)
    const dLng = Number(body?.dest_lng)

    if (![oLat, oLng, dLat, dLng].every(Number.isFinite)) {
      return json({ error: 'Coordenadas inválidas.' }, 400)
    }
    if (oLat < -90 || oLat > 90 || dLat < -90 || dLat > 90) {
      return json({ error: 'Latitud fuera de rango.' }, 400)
    }
    if (oLng < -180 || oLng > 180 || dLng < -180 || dLng > 180) {
      return json({ error: 'Longitud fuera de rango.' }, 400)
    }

    const controller = new AbortController()
    const timeout = setTimeout(() => controller.abort(), 4000)

    try {
      const url =
        `https://router.project-osrm.org/route/v1/driving/` +
        `${oLng},${oLat};${dLng},${dLat}?overview=full&geometries=geojson`
      const res = await fetch(url, { signal: controller.signal })
      clearTimeout(timeout)
      if (!res.ok) throw new Error('OSRM respondió ' + res.status)
      const data = await res.json()
      const route = data?.routes?.[0]
      const coords = route?.geometry?.coordinates
      if (!Array.isArray(coords) || coords.length === 0) throw new Error('Sin geometría')

      const points = coords.map((c: number[]) => ({ lat: c[1], lng: c[0] }))
      return json({
        points,
        distance_km: Math.round((route.distance / 1000) * 100) / 100,
        duration_min: Math.max(1, Math.round(route.duration / 60)),
        is_fallback: false,
      })
    } catch (_e) {
      clearTimeout(timeout)
      return json(fallback(oLat, oLng, dLat, dLng))
    }
  } catch (e) {
    console.error(e)
    return json({ error: 'Error interno al calcular la ruta.' }, 500)
  }
})
