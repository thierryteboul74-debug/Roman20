import React, { useEffect, useState } from "react";
import { api } from "../api";

const PROFILES = {
  local: "Question factuelle : passages méso précis + résumés d'épisodes et de chapitres ciblés",
  causal: "Pourquoi / comment : meilleur passage élargi au macro + épisodes + chapitres",
  interpretive: "Interprétation : synopsis + 8 chapitres + épisodes + passages + faits du graphe",
  global: "Tout le récit : synopsis + TOUS les chapitres dans l'ordre + épisodes + itinéraire du graphe",
};
const KIND = { S: "Passage", C: "Chapitre", M: "Épisode", R: "Synopsis", F: "Fait", T: "Chronologie", I: "Itinéraire" };
const CITATION = /\[((?:[SCMF]\d+|R|T|I)(?:\s*,\s*(?:[SCMF]\d+|R|T|I))*)\]/g;

// Retrouve la source d'un libellé cité ([S2], [C12], [M30], [R], [F1], [T], [I]) dans la réponse de l'API.
export function resolveLabel(res, label) {
  const kind = label[0];
  if (kind === "S") {
    const p = res.passages.find((x) => x.label === label);
    return p && { kind: "chunk", chunkId: p.chunk_id, label, meta: p };
  }
  if ("CMR".includes(kind)) {
    const s = res.summaries.find((x) => x.label === label);
    return s && { kind: "summary", summary: s };
  }
  if (kind === "F") {
    const f = res.facts.find((x) => x.label === label);
    return f && { kind: "fact", fact: f };
  }
  if (kind === "T") return { kind: "list", title: "Chronologie de la relation [T]", items: res.timeline.map((t) => `ch. ${t.chapter} — ${t.label} : « ${t.text} »`) };
  if (kind === "I") return { kind: "list", title: "Itinéraire tiré du graphe [I]", items: res.itinerary.map((s) => `${s.place} (ch. ${s.chapter})`) };
  return null;
}

// Libellés [F…] réellement cités dans le texte de la réponse.
export function citedFactLabels(res) {
  const labels = new Set();
  res.answer.replace(CITATION, (_m, inner) => { inner.split(",").forEach((l) => labels.add(l.trim())); return _m; });
  return [...labels].filter((l) => l.startsWith("F"));
}

// Gras Markdown (**…**) rendu en <strong> ; le reste du texte est laissé tel quel.
function withBold(text, key) {
  return text.split(/(\*\*[^*]+\*\*)/g).map((part, i) =>
    part.startsWith("**") && part.endsWith("**") ? <strong key={`${key}-${i}`}>{part.slice(2, -2)}</strong> : part
  );
}

function Answer({ res, onOpen }) {
  const parts = [];
  let last = 0;
  res.answer.replace(CITATION, (match, inner, offset) => {
    parts.push(...withBold(res.answer.slice(last, offset), offset));
    inner.split(",").map((s) => s.trim()).forEach((label) => {
      const target = resolveLabel(res, label);
      parts.push(
        <button key={`${offset}-${label}`} className={`cite k-${label[0]}`} disabled={!target}
                title={target ? `${KIND[label[0]]} ${label}` : "source non transmise"} onClick={() => onOpen(target)}>
          {label}
        </button>
      );
    });
    last = offset + match.length;
    return match;
  });
  parts.push(...withBold(res.answer.slice(last), "end"));
  return <div className="answer">{parts}</div>;
}

function Context({ res, onOpen }) {
  const [tab, setTab] = useState("passages");
  const tabs = [
    ["passages", `Passages (${res.passages.length})`],
    ["summaries", `Résumés (${res.summaries.length})`],
    ["graph", `Graphe (${res.facts.length} faits${res.timeline.length ? ", chronologie" : ""}${res.itinerary.length ? ", itinéraire" : ""})`],
  ];
  return (
    <div className="context">
      <div className="subtabs">
        {tabs.map(([key, label]) => (
          <button key={key} className={tab === key ? "on" : ""} onClick={() => setTab(key)}>{label}</button>
        ))}
      </div>
      {tab === "passages" && (
        <ul className="srclist">
          {res.passages.map((p) => (
            <li key={p.label}>
              <button className="cite k-S" onClick={() => onOpen(resolveLabel(res, p.label))}>{p.label}</button>
              <span className={`lvl lvl-${p.level}`}>{p.level}</span>
              <span>Chapitre {p.chapter}, p. {p.pages}</span>
              <span className="muted"> · score {p.final ?? "—"} (rerank {p.rerank ?? "—"}) · canaux {Object.keys(p.ranks || {}).join(", ")}</span>
              <div className="excerpt">{p.text.slice(0, 260)}…</div>
            </li>
          ))}
        </ul>
      )}
      {tab === "summaries" && (
        <ul className="srclist">
          {res.summaries.map((s) => (
            <li key={s.label}>
              <button className={`cite k-${s.label[0]}`} onClick={() => onOpen({ kind: "summary", summary: s })}>{s.label}</button>
              <span className={`lvl lvl-${s.level}`}>{{ book: "synopsis", chapter: "chapitre", macro: "épisode" }[s.level]}</span>
              <span>{s.level === "book" ? "Synopsis du roman" : `Chapitre ${s.chapter}${s.pages ? `, p. ${s.pages}` : ""}`}</span>
              <div className="excerpt">{s.content.slice(0, 260)}…</div>
            </li>
          ))}
          {res.summaries.length === 0 && <li className="muted">Aucun résumé pour ce profil.</li>}
        </ul>
      )}
      {tab === "graph" && (
        <div>
          <ul className="srclist">
            {res.facts.map((f) => (
              <li key={f.label}>
                <button className="cite k-F" onClick={() => onOpen({ kind: "fact", fact: f })}>{f.label}</button>
                <strong>{f.subject}</strong> — {f.predicate} → <strong>{f.object}</strong>
                <span className="muted"> · confiance {f.confidence}/100 · {f.assertion}</span>
              </li>
            ))}
            {res.facts.length === 0 && <li className="muted">Aucun fait du graphe (aucune entité reconnue dans la question).</li>}
          </ul>
          {res.timeline.length > 0 && (
            <>
              <h4>Chronologie de la relation [T]</h4>
              <ol className="timeline">{res.timeline.map((t, i) => <li key={i}><b>ch. {t.chapter}</b> {t.label} — <i>« {t.text} »</i></li>)}</ol>
            </>
          )}
          {res.itinerary.length > 0 && (
            <>
              <h4>Itinéraire tiré du graphe [I]</h4>
              <div className="route">{res.itinerary.map((s, i) => <span key={i}>{s.place} <small>ch. {s.chapter}</small></span>)}</div>
            </>
          )}
        </div>
      )}
    </div>
  );
}

// Réponse conservée (étape 5.3) : déjà calculée pour ce graphe, resservie sans appel au modèle de réponse.
function CacheBadge({ res }) {
  if (!res.cached) return null;
  const c = res.cache || {};
  const how = { exact: "même question", similar: `question équivalente (similarité ${c.similarity}${c.verified ? ", vérifiée par l'IA" : ""})`,
                reopened: "réponse rouverte depuis la carte" }[c.level] || "";
  const title = `${how} · calculée le ${c.computed_at ? new Date(c.computed_at).toLocaleString("fr-FR") : "?"}` +
                ` · ${c.saved_usd ?? 0} $ économisés · resservie ${c.reuse_count ?? 0} fois`;
  return <span className="badge cached" title={title}>réponse conservée · {how}</span>;
}

// Avis du lecteur : 👎 retire la réponse du partage (elle reste conservée) ; « Régénérer » recalcule (payant).
function Feedback({ work, res, onRegenerate, disabled }) {
  const [value, setValue] = useState(null);
  const [revoked, setRevoked] = useState(false);
  const send = async (next) => {
    const v = value === next ? "none" : next;
    try {
      const out = await api.feedback(work.id, res.message_id, v);
      setValue(v === "none" ? null : v);
      setRevoked(out.revoked);
    } catch { /* avis facultatif : on n'interrompt pas la lecture */ }
  };
  if (!res.answer_record_id) return null;
  return (
    <div className="feedback small">
      <button className={`fb ${value === "up" ? "on" : ""}`} title="Bonne réponse" onClick={() => send("up")}>👍</button>
      <button className={`fb ${value === "down" ? "on" : ""}`} title="Mauvaise réponse : elle ne sera plus proposée aux autres lecteurs" onClick={() => send("down")}>👎</button>
      {revoked && <span className="muted">retirée du partage</span>}
      <button className="link" disabled={disabled} onClick={() => onRegenerate(res.question)}
              title="Nouveau calcul complet (appel payant), même si une réponse équivalente est conservée">
        Régénérer
      </button>
    </div>
  );
}

// compact : colonne à côté du graphe ; inject : { text, nonce } pour pré-remplir la question depuis le graphe ;
// onResult : notifie le graphe de chaque réponse (surlignage des entités et des faits utilisés) ;
// replay : { res, nonce } réponse conservée rouverte depuis la carte (aucun appel IA).
export default function ChatView({ work, onOpen, onBudget, compact = false, inject = null, onResult = null, replay = null }) {
  const [question, setQuestion] = useState("");
  const [campaign, setCampaign] = useState(null);
  const [history, setHistory] = useState([]);
  const [chatId, setChatId] = useState(null);
  const [followUp, setFollowUp] = useState(false);
  const [loading, setLoading] = useState(false);
  const [error, setError] = useState(null);

  useEffect(() => { api.suggestions(work.id).then(setCampaign).catch(() => {}); }, [work.id]);
  useEffect(() => { if (inject?.text) setQuestion(inject.text); }, [inject]);
  useEffect(() => {
    if (!replay?.res) return;
    setHistory((h) => [replay.res, ...h.filter((x) => x.message_id !== replay.res.message_id)]);
    onResult?.(replay.res);
    scrollToLatest();
  }, [replay]); // eslint-disable-line

  // La réponse arrive en haut de l'historique : on fait défiler la COLONNE du chat (pas la page entière,
  // qui décalerait le graphe).
  const scrollToLatest = () => setTimeout(() => {
    const turn = document.getElementById("latest-turn");
    const column = turn?.closest(".graph-chat");
    if (column) column.scrollTo({ top: column.scrollTop + turn.getBoundingClientRect().top - column.getBoundingClientRect().top - 8, behavior: "smooth" });
    else turn?.scrollIntoView({ behavior: "smooth", block: "nearest" });
  }, 50);

  const ask = async (text, { fresh = false } = {}) => {
    const q = (text ?? question).trim();
    if (!q || loading) return;
    setLoading(true);
    setError(null);
    try {
      const res = await api.ask(work.id, q, followUp && !fresh ? chatId : null, { fresh });
      setChatId(res.chat_id);
      setHistory((h) => [res, ...h]);
      onBudget(res.budget);
      onResult?.(res);
      scrollToLatest();
      if (!text) setQuestion("");
    } catch (e) {
      setError(e.message);
    } finally {
      setLoading(false);
    }
  };

  return (
    <div className={`chat ${compact ? "compact" : ""}`}>
      <section className="card ask">
        <form onSubmit={(e) => { e.preventDefault(); ask(); }}>
          <input value={question} onChange={(e) => setQuestion(e.target.value)} disabled={loading}
                 placeholder="Posez une question sur l'intrigue, les personnages, les lieux, l'interprétation…" />
          <button type="submit" className="primary" disabled={loading || !question.trim()}>
            {loading ? "Réflexion…" : "Envoyer"}
          </button>
        </form>
        <div className="options">
          <label>
            <input type="checkbox" checked={followUp} onChange={(e) => setFollowUp(e.target.checked)} />
            Poursuivre la même conversation (questions de suivi)
          </label>
          {chatId && followUp && <span className="muted">conversation n° {chatId}</span>}
          <span className="muted">Chaque nouvelle question est un appel réel (≈ 0,002 à 0,004 $) ; une question déjà résolue sur ce livre est resservie gratuitement.</span>
        </div>
        {error && <p className="error">Erreur : {error}</p>}
        {campaign?.questions?.length > 0 && (
          <details className="campaign" open={!compact && history.length === 0}>
            <summary>Questions de la campagne d'évaluation ({campaign.questions.length})</summary>
            {Object.entries(campaign.families).map(([code, name]) => (
              <div key={code} className="family">
                <h4>{code} · {name}</h4>
                {campaign.questions.filter((q) => q.family === code).map((q) => (
                  <button key={q.id} className="suggest" disabled={loading} onClick={() => ask(q.question)} title={`Teste : ${q.tests}`}>
                    <b>{q.id}</b> {q.question}
                  </button>
                ))}
              </div>
            ))}
          </details>
        )}
      </section>

      {compact && <div id="chapter-slot" />}
      {compact && <div id="entity-slot" />}

      {loading && <div className="card muted">Recherche hybride, rerank et génération en cours (5 à 15 s)…</div>}

      {history.map((res, index) => (
        <article key={`${res.message_id}-${res.reopened ? "r" : "a"}`} id={index === 0 ? "latest-turn" : undefined} className={`card turn ${index === 0 ? "latest" : ""}`}>
          <div className="q">{res.question}</div>
          <div className="badges">
            <span className={`badge p-${res.analysis.profile}`} title={PROFILES[res.analysis.profile]}>profil {res.analysis.profile}</span>
            <span className="badge">intention {res.analysis.intent}</span>
            <span className="badge">portée {res.analysis.scope}</span>
            {res.entities.length > 0 && <span className="badge">entités : {res.entities.map((e) => e.alias).join(", ")}</span>}
            <span className="badge muted">{res.seconds} s · {res.cost_usd.toFixed(4)} $</span>
            <CacheBadge res={res} />
          </div>
          <p className="profile-note">{PROFILES[res.analysis.profile]}</p>
          {onResult && (
            <button className="link" onClick={() => onResult(res, { reveal: true })}>
              afficher dans le graphe les entités et les faits de cette réponse
            </button>
          )}
          <Answer res={res} onOpen={onOpen} />
          <Feedback work={work} res={res} disabled={loading} onRegenerate={(q) => ask(q, { fresh: true })} />
          {compact ? (
            <details className="sources-fold">
              <summary>Sources et contexte envoyés au modèle ({res.passages.length + res.summaries.length + res.facts.length})</summary>
              <Context res={res} onOpen={onOpen} />
            </details>
          ) : (
            <Context res={res} onOpen={onOpen} />
          )}
        </article>
      ))}
    </div>
  );
}
