import React, { useEffect, useState } from "react";
import { api } from "../api";
import { SummaryBody } from "./ChaptersView";

// Tiroir des sources : passage intégral (méso / macro / micro), résumé, fait du graphe, liste.
export default function SourceDrawer({ work, target, onOpen, onClose }) {
  const [chunk, setChunk] = useState(null);
  const [error, setError] = useState(null);
  const chunkId = target?.kind === "chunk" ? target.chunkId : null;

  useEffect(() => {
    setChunk(null);
    setError(null);
    if (!chunkId) return;
    api.chunk(work.id, chunkId).then(setChunk).catch((e) => setError(e.message));
  }, [work.id, chunkId]);

  if (!target) return null;
  const quote = target.quote;
  const highlighted = (text) => {
    const i = quote ? text.indexOf(quote) : -1;
    if (i < 0) return text;
    return <>{text.slice(0, i)}<mark>{quote}</mark>{text.slice(i + quote.length)}</>;
  };

  return (
    <div className="backdrop" onClick={onClose}>
      <aside className="drawer" onClick={(e) => e.stopPropagation()}>
        <div className="drawer-head">
          <div>
            {target.kind === "chunk" && <h3>{target.label || "Passage"} · {chunk ? `chapitre ${chunk.chapter}, p. ${chunk.pages}` : "…"}</h3>}
            {target.kind === "summary" && <h3>[{target.summary.label}] {{ book: "Synopsis", chapter: `Résumé du chapitre ${target.summary.chapter}`, macro: `Épisode, chapitre ${target.summary.chapter}, p. ${target.summary.pages}` }[target.summary.level]}</h3>}
            {target.kind === "fact" && <h3>[{target.fact.label}] Fait du graphe</h3>}
            {target.kind === "list" && <h3>{target.title}</h3>}
          </div>
          <button onClick={onClose}>Fermer</button>
        </div>

        {error && <p className="error">{error}</p>}
        {target.kind === "chunk" && chunk && (
          <>
            <p className="muted">
              <span className={`lvl lvl-${chunk.level}`}>{chunk.level}</span> chunk n° {chunk.id}
              {chunk.parent_id && (
                <button className="link" onClick={() => onOpen({ kind: "chunk", chunkId: chunk.parent_id, label: `parent ${chunk.parent_level}` })}>
                  voir le passage {chunk.parent_level} parent
                </button>
              )}
            </p>
            <div className="fulltext">{highlighted(chunk.text)}</div>
          </>
        )}
        {target.kind === "summary" && (
          <>
            <SummaryBody summary={target.summary} />
            {target.summary.chunk_id && (
              <button className="link" onClick={() => onOpen({ kind: "chunk", chunkId: target.summary.chunk_id, label: "Texte de l'épisode" })}>
                lire le texte intégral de l'épisode
              </button>
            )}
          </>
        )}
        {target.kind === "fact" && (
          <>
            <p className="fact"><strong>{target.fact.subject}</strong> — {target.fact.predicate} → <strong>{target.fact.object}</strong></p>
            <p className="muted">confiance {target.fact.confidence}/100 · {target.fact.assertion}</p>
            {target.fact.quote && <blockquote>« {target.fact.quote} »</blockquote>}
            {target.fact.chunk_id && (
              <button className="link" onClick={() => onOpen({ kind: "chunk", chunkId: target.fact.chunk_id, label: "Preuve", quote: target.fact.quote })}>
                voir la citation dans son passage
              </button>
            )}
          </>
        )}
        {target.kind === "list" && <ol className="events">{target.items.map((t, i) => <li key={i}>{t}</li>)}</ol>}
      </aside>
    </div>
  );
}
