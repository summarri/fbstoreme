import { fetchURL } from './utils'
import { getApiPath } from '@/utils/url.js'

/**
 * Fetch dashboard stats for the current user.
 * @param {string} period - '7d' | '30d' | '6m' | '12m' (default '6m')
 */
export async function getDashboardStats(period = '6m') {
  const base = getApiPath('dashboard')
  const url = `${base}?period=${encodeURIComponent(period)}`
  const res = await fetchURL(url)
  if (!res.ok) {
    throw new Error(`Failed to fetch dashboard stats: ${res.statusText}`)
  }
  return res.json()
}
