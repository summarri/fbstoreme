import { fetchURL } from "./utils";

/**
 * List saved versions for a file.
 * @param {string} source
 * @param {string} path  - absolute path within source (e.g. "/docs/readme.txt")
 * @returns {Promise<Array<{id: string, timestamp: string, size: number}>>}
 */
export async function listVersions(source, path) {
  const url = `/api/versions?source=${encodeURIComponent(source)}&path=${encodeURIComponent(path)}`;
  const res = await fetchURL(url, {});
  if (res.status !== 200) throw new Error(`Failed to list versions: ${res.status}`);
  return res.json();
}

/**
 * Restore a saved version (replaces the live file).
 * @param {string} source
 * @param {string} path
 * @param {string} id  - version timestamp id
 */
export async function restoreVersion(source, path, id) {
  const url = `/api/versions/restore?source=${encodeURIComponent(source)}&path=${encodeURIComponent(path)}&id=${encodeURIComponent(id)}`;
  const res = await fetchURL(url, { method: "POST" });
  if (res.status !== 200) throw new Error(`Failed to restore version: ${res.status}`);
}

/**
 * Delete a saved version.
 * @param {string} source
 * @param {string} path
 * @param {string} id
 */
export async function deleteVersion(source, path, id) {
  const url = `/api/versions?source=${encodeURIComponent(source)}&path=${encodeURIComponent(path)}&id=${encodeURIComponent(id)}`;
  const res = await fetchURL(url, { method: "DELETE" });
  if (res.status !== 200) throw new Error(`Failed to delete version: ${res.status}`);
}
