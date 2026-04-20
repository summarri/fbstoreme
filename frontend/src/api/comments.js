import { fetchURL, fetchJSON } from './utils'
import { getApiPath } from '@/utils/url.js'
import { notify } from '@/notify'

/**
 * List all comments for a file.
 * @param {string} source
 * @param {string} path
 */
export async function listComments(source, path) {
  try {
    const apiPath = getApiPath('comments', { source, path })
    return await fetchJSON(apiPath)
  } catch (err) {
    notify.showError(err.message || 'Failed to load comments')
    throw err
  }
}

/**
 * Add a comment to a file.
 * @param {string} source
 * @param {string} path
 * @param {string} text
 */
export async function addComment(source, path, text) {
  const apiPath = getApiPath('comments')
  const res = await fetchURL(apiPath, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({ source, path, text }),
  })
  if (!res.ok) {
    const t = await res.text()
    throw new Error(t || `Failed to add comment (${res.status})`)
  }
  return res.json()
}

/**
 * Delete a specific comment.
 * @param {string} source
 * @param {string} path
 * @param {string} id - comment ID
 */
export async function deleteComment(source, path, id) {
  const apiPath = getApiPath('comments', { source, path, id })
  const res = await fetchURL(apiPath, { method: 'DELETE' })
  if (!res.ok) {
    const t = await res.text()
    throw new Error(t || `Failed to delete comment (${res.status})`)
  }
}
