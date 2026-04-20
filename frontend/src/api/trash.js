import { fetchURL, fetchJSON } from './utils'
import { getApiPath } from '@/utils/url.js'
import { notify } from '@/notify'

/**
 * List all items in the trash for a given source.
 * @param {string} source
 */
export async function listTrash(source) {
  try {
    const apiPath = getApiPath('trash', { source })
    return await fetchJSON(apiPath)
  } catch (err) {
    notify.showError(err.message || 'Failed to list trash')
    throw err
  }
}

/**
 * Restore a trashed item back to its original location.
 * @param {string} source
 * @param {string} name - the item name in .trash/
 */
export async function restoreTrashItem(source, name) {
  const apiPath = getApiPath('trash/restore')
  const res = await fetchURL(apiPath, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({ source, name }),
  })
  if (!res.ok) {
    const text = await res.text()
    throw new Error(text || `Failed to restore (${res.status})`)
  }
}

/**
 * Permanently delete a specific item from trash.
 * @param {string} source
 * @param {string} name - the item name in .trash/
 */
export async function deleteTrashItem(source, name) {
  const apiPath = getApiPath('trash', { source, name })
  const res = await fetchURL(apiPath, { method: 'DELETE' })
  if (!res.ok) {
    const text = await res.text()
    throw new Error(text || `Failed to delete (${res.status})`)
  }
}

/**
 * Empty the entire trash for a given source.
 * @param {string} source
 */
export async function emptyTrash(source) {
  const apiPath = getApiPath('trash/empty', { source })
  const res = await fetchURL(apiPath, { method: 'DELETE' })
  if (!res.ok) {
    const text = await res.text()
    throw new Error(text || `Failed to empty trash (${res.status})`)
  }
}
