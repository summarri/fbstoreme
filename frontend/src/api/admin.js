import { fetchJSON, fetchURL } from "./utils";
import { globalVars } from "@/utils/constants";

const base = globalVars.baseURL + "api/admin";

export async function getAdminUsers() {
  return fetchJSON(`${base}/users`);
}

export async function updateUserQuota(userId, storageQuotaBytes) {
  return fetchURL(`${base}/users/quota?id=${userId}`, {
    method: "PUT",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify({ storageQuota: storageQuotaBytes }),
  });
}

export async function getActivity(params = {}) {
  const q = new URLSearchParams();
  if (params.limit) q.set("limit", params.limit);
  if (params.from)  q.set("from", params.from);
  if (params.to)    q.set("to", params.to);
  return fetchJSON(`${base}/activity?${q}`);
}

export async function getStorageInfo() {
  return fetchJSON(`${base}/storage`);
}

export async function setUserRole(userId, isAdmin) {
  return fetchURL(`${base}/users/role?id=${userId}`, {
    method: "PUT",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify({ isAdmin }),
  });
}

export async function deleteUser(userId, adminPassword) {
  return fetchURL(`${base}/users?id=${userId}`, {
    method: "DELETE",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify({ password: adminPassword }),
  });
}
