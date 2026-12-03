import React, { useEffect, useState } from "react";
import { api } from "../api";

function Structured({ data }) {
  if (!data) return null;
  const list = (key, label, sep = " → ") =>
    data[key]?.length ? <p className="facts"><b>{label} :</b> {data[key].join(sep)}</p> : null;
  return (
    <>
      {list("places_in_order", "Lieux")}
      {list("transports", "Déplacements", " ; ")}
      {list("time_markers", "Repères de temps", " ; ")}
      {data.events?.length > 0 && (
        <ol className="events">
          {data.events.map((e, i) => (
            <li key={i}>{e.description}{e.place && <span className="muted"> — {e.place}</span>}{e.transport && <span className="muted"> ({e.transport})</span>}</li>
          ))}
        </ol>
      )}
    </>
  );
}

export function SummaryBody({ summary }) {
  const d = summary.structured || {};
  return (
    <div>
      <p className="summary-text">{summary.content}</p>
      <Structured data={d} />
      {d.characters?.length > 0 && typeof d.characters[0] === "object" && (
        <ul className="events">{d.characters.map((c, i) => <li key={i}><b>{c.name}</b> : {c.role} — {c.evolution}</li>)}</ul>
      )}
      {d.themes?.length > 0 && <p className="facts"><b>Thèmes :</b> {d.themes.join(" ; ")}</p>}
      {summary.level === "book" && (
        <p className="muted small">L'itinéraire généré du synopsis n'est pas envoyé au chatbot (jugé peu fiable) ; l'ordre vient des lieux de chaque chapitre.</p>
      )}
    </div>
  );
}

export default function ChaptersView({ work, onOpen }) {
  const [data, setData] = useState(null);
  const [error, setError] = useState(null);
  useEffect(() => { api.chapters(work.id).then(setData).catch((e) => setError(e.message)); }, [work.id]);

  if (error) return <div className="card error">{error}</div>;
  if (!data) return <div className="card muted">Chargement des résumés…</div>;
  return (
    <div className="chapters">
      {data.synopsis && (
        <details className="card">
          <summary><b>[R] Synopsis du roman</b></summary>
          <SummaryBody summary={data.synopsis} />
        </details>
      )}
      {data.chapters.map((c) => (
        <details key={c.id} className="card chapter">
          <summary>
            <b>Chapitre {c.title}</b>
            <span className="muted"> · [C{c.position}] · {c.episodes.length} épisode(s)</span>
            {c.summary && <div className="excerpt">{c.summary.content.slice(0, 180)}…</div>}
          </summary>
          {c.summary ? <SummaryBody summary={c.summary} /> : <p className="muted">Pas de résumé.</p>}
          {c.episodes.length > 0 && <h4>Épisodes (chunks macro)</h4>}
          {c.episodes.map((m) => (
            <div key={m.id} className="episode">
              <button className="cite k-M" onClick={() => onOpen({ kind: "summary", summary: m })}>{m.label}</button>
              <span className="muted">p. {m.pages}</span> {m.content}
            </div>
          ))}
        </details>
      ))}
    </div>
  );
}
