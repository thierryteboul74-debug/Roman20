import React, { useEffect, useState } from "react";
import { api } from "./api";
import ChatView from "./components/ChatView";
import ChaptersView from "./components/ChaptersView";
import GraphView from "./components/GraphView";
import SourceDrawer from "./components/SourceDrawer";

export default function App() {
  const [works, setWorks] = useState([]);
  const [work, setWork] = useState(null);
  const [tab, setTab] = useState("chat");
  const [drawer, setDrawer] = useState(null);
  const [budget, setBudget] = useState(null);
  const [error, setError] = useState(null);
  const [inject, setInject] = useState(null);
  const [chatResult, setChatResult] = useState(null);
  const [replay, setReplay] = useState(null);
  // Épingle de question sur la carte : la réponse CONSERVÉE est rouverte dans le chat (aucun appel IA).
  const reopen = (messageId) =>
    api.answer(work.id, messageId).then((res) => setReplay({ res, nonce: Date.now() })).catch((e) => setError(e.message));

  useEffect(() => {
    api.works()
      .then((list) => {
        setWorks(list);
        if (list.length === 1) setWork(list[0]);
        if (list[0]) setBudget(list[0].budget);
      })
      .catch((e) => setError(`API indisponible (${e.message}).`));
  }, []);

  return (
    <div className="shell">
      <header className="topbar">
        <div className="brand" onClick={() => setWork(null)}>
          <div className="mark">R2</div>
          <div>
            <div className="brand-title">Roman 2.0</div>
            <div className="brand-sub">Sandpit · {work ? `${work.title} — ${work.author}` : "RAG + GraphRAG"}</div>
          </div>
        </div>
        {work && (
          <nav className="tabs">
            <button className={tab === "chat" ? "on" : ""} onClick={() => setTab("chat")}>Conversation</button>
            <button className={tab === "graph" ? "on" : ""} onClick={() => setTab("graph")}>Graphe + chat</button>
            <button className={tab === "chapters" ? "on" : ""} onClick={() => setTab("chapters")}>Chapitres et résumés</button>
          </nav>
        )}
        {budget && (
          <div className="budget" title="Budget de la campagne IA (plafond appliqué en base)">
            {budget.spent_usd.toFixed(3)} $ / {budget.cap_usd} $
          </div>
        )}
      </header>

      <main className={`main ${tab === "graph" && work ? "wide" : ""}`}>
        {error && <div className="card error">{error}</div>}
        {!work && !error && (
          <div className="library">
            <h1>Livres interrogeables</h1>
            {works.length === 0 && <p className="muted">Aucun livre avec un graphe actif : lancer bin/rails roman:process.</p>}
            {works.map((w) => (
              <button key={w.id} className="card work" onClick={() => setWork(w)}>
                <strong>{w.title}</strong>
                <span className="muted">{w.author}</span>
                <span className="stats">
                  {w.corpus?.pages} pages · {w.corpus?.chapters} chapitres · chunks macro {w.corpus?.chunks?.macro} / méso {w.corpus?.chunks?.meso} / micro {w.corpus?.chunks?.micro}
                </span>
                <span className="stats">
                  graphe {w.graph_id} ({w.consolidation}) : {w.entities} entités, {w.relations} relations · résumés : {w.summaries?.chapter || 0} chapitres, {w.summaries?.macro || 0} épisodes, {w.summaries?.book ? "synopsis" : "pas de synopsis"}
                </span>
              </button>
            ))}
          </div>
        )}
        {work && tab === "chat" && <ChatView work={work} onOpen={setDrawer} onBudget={setBudget} />}
        {work && tab === "chapters" && <ChaptersView work={work} onOpen={setDrawer} />}
        {work && tab === "graph" && (
          <div className="graph-layout">
            <div className="graph-chat">
              <ChatView work={work} onOpen={setDrawer} onBudget={setBudget} compact inject={inject} replay={replay}
                        onResult={(res, opts) => setChatResult({ res, reveal: !!opts?.reveal, nonce: Date.now() })} />
            </div>
            <GraphView work={work} onOpen={setDrawer} chatResult={chatResult} onReopen={reopen}
                       onAsk={(text) => setInject({ text, nonce: Date.now() })} />
          </div>
        )}
      </main>

      {work && <SourceDrawer work={work} target={drawer} onOpen={setDrawer} onClose={() => setDrawer(null)} />}
    </div>
  );
}
