// Runtime SPA config. The edge container writes /config.json at start from
// CARTO_API_KEY, so the key can rotate without rebuilding the image.
// The build-time VITE_CARTO_API_KEY remains as a local-dev fallback.

let cartoApiKey = import.meta.env.VITE_CARTO_API_KEY || ''
let loaded = false

export async function loadRuntimeConfig() {
  if (loaded) return
  loaded = true
  try {
    const resp = await fetch('/config.json', { cache: 'no-store' })
    if (!resp.ok) return
    const cfg = await resp.json()
    if (cfg && typeof cfg.cartoApiKey === 'string' && cfg.cartoApiKey) {
      cartoApiKey = cfg.cartoApiKey
    }
  } catch (e) {
    // keep the build-time fallback
  }
}

export function getCartoApiKey() {
  return cartoApiKey
}
