// Client de l'API JSON de la page sandpit (app/controllers/api/v1/*), réservée aux utilisateurs connectés.
async function request(path, options = {}) {
  const res = await fetch(`/api/v1${path}`, {
    headers: { Accept: "application/json", "Content-Type": "application/json" },
    ...options,
  });
  const data = await res.json().catch(() => ({}));
  if (res.status === 401) throw new Error("Session expirée : reconnectez-vous à Roman 2.0, puis rechargez la page.");
  if (!res.ok) throw new Error(data.error || `HTTP ${res.status}`);
  return data;
}

export const api = {
  works: () => request("/works"),
  suggestions: (id) => request(`/works/${id}/suggestions`),
  chapters: (id) => request(`/works/${id}/chapters`),
  chunk: (id, chunkId) => request(`/works/${id}/chunks/${chunkId}`),
  timeline: (id) => request(`/works/${id}/graph/timeline`),
  graph: (id, params) => request(`/works/${id}/graph?${new URLSearchParams(params)}`),
  entity: (id, entityId, params) => request(`/works/${id}/graph/entities/${entityId}?${new URLSearchParams(params)}`),
  ask: (id, question, chatId) =>
    request(`/works/${id}/ask`, { method: "POST", body: JSON.stringify({ question, chat_id: chatId || undefined }) }),
};
