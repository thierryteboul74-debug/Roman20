// Journal d'exploration du lecteur (étape 5.3) : les gestes sont mis en file et envoyés par paquets
// (toutes les 3 s, ou dès 20 gestes, ou quand la page est quittée) pour ne jamais ralentir l'interface.
import { api } from "./api";

const FLUSH_MS = 3000;
const MAX_QUEUE = 20;

export function createTracker(workId, onFlushed) {
  let queue = [];
  let timer = null;

  const flush = async () => {
    clearTimeout(timer);
    timer = null;
    if (queue.length === 0) return;
    const batch = queue;
    queue = [];
    try {
      await api.explore(workId, batch);
      onFlushed?.();
    } catch {
      queue = [...batch, ...queue].slice(-200); // nouvel essai au prochain envoi
    }
  };

  const track = (event) => {
    queue.push(event);
    if (queue.length >= MAX_QUEUE) flush();
    else if (!timer) timer = setTimeout(flush, FLUSH_MS);
  };

  const onHide = () => { if (document.visibilityState === "hidden") flush(); };
  document.addEventListener("visibilitychange", onHide);

  return {
    track,
    flush,
    dispose: () => { document.removeEventListener("visibilitychange", onHide); flush(); },
  };
}
