import React, { useCallback, useEffect, useMemo, useRef, useState } from "react";
import { createPortal } from "react-dom";
import { forceCenter, forceCollide, forceLink, forceManyBody, forceSimulation, forceX, forceY } from "d3-force";
import { api } from "../api";
import { createTracker } from "../exploration";
import { citedFactLabels } from "./ChatView";
import BookStrip, { scopeLabel } from "./BookStrip";
import { SummaryBody } from "./ChaptersView";

// Exploration PROGRESSIVE du Knowledge Graph actif :
//  - vue initiale limitée (entités les plus mentionnées des types choisis, liens les plus sûrs entre elles) ;
//  - clic : détail de l'entité ; « Développer » : ajoute ses N meilleurs voisins ;
//  - filtres : types d'entités, confiance minimale, nombre de liens affichés ;
//  - surlignage des entités et faits utilisés par la dernière réponse du chat ;
//  - « Mon exploration » (étape 5.3) : carte personnelle du lecteur, conservée d'une visite à l'autre :
//    brouillard (non visité, atténué mais lisible), frontière (voisins à découvrir, anneau pointillé),
//    fil d'Ariane (dernières fiches ouvertes, numérotées), épingles de questions (réponse conservée rouverte).
// Couleurs du système de design Roman 2.0 : personnages prune, lieux beige, organisations cuivre, objets sable.
export const TYPE_COLORS = { character: "#4a2333", location: "#eadcc6", organization: "#a0562b", object: "#c9a27a", other: "#b8aaa2" };
export const TYPE_LABELS = { character: "Personnages", location: "Lieux", organization: "Organisations", object: "Objets", other: "Autres" };
// Questions proposées pour une entité, selon son TYPE (on ne demande pas « Qui est Suez ? »).
// Formulations neutres (guillemets) pour éviter les accords et les articles (« à Suez », « en Inde »…).
// `partner` : l'entité la plus fortement liée dans le graphe, pour une question de relation.
export function questionsFor(entity, partner) {
  const n = entity.name;
  const q = {
    character: [`Qui est ${n} et quel est son rôle dans le roman ?`,
                `Comment ${n} évolue-t-il au cours du récit ?`],
    location: [`Que se passe-t-il au lieu « ${n} » dans le roman ?`,
               `Quel rôle le lieu « ${n} » joue-t-il dans le voyage de Phileas Fogg ?`],
    organization: [`Qu'est-ce que « ${n} » et quel rôle joue cette organisation dans le récit ?`],
    object: [`Qu'est-ce que « ${n} » et quelle est son importance dans le récit ?`],
    other: [`Que représente « ${n} » dans le roman ?`],
  }[entity.type] || [`Que représente « ${n} » dans le roman ?`];
  if (partner) q.push(`Quel est le lien entre ${n} et ${partner.name} ?`);
  return q;
}
const radius = (n) => 6 + Math.sqrt(n.mentions || 1) * 1.1;

export default function GraphView({ work, onOpen, onAsk, chatResult, onReopen }) {
  const [types, setTypes] = useState(new Set(["character", "location"]));
  const [initialNodes, setInitialNodes] = useState(20);
  const [maxEdges, setMaxEdges] = useState(40);
  const [minConf, setMinConf] = useState(60);
  const [expandLimit, setExpandLimit] = useState(6);
  const [typeCounts, setTypeCounts] = useState({});
  const [selected, setSelected] = useState(null);
  const [details, setDetails] = useState(null);
  const [hover, setHover] = useState(null);
  const [hoverEdge, setHoverEdge] = useState(null);
  const [notice, setNotice] = useState(null);
  const [loading, setLoading] = useState(false);
  const [error, setError] = useState(null);
  const [, setFrame] = useState(0);
  const [view, setView] = useState({ x: 0, y: 0, k: 1 });
  const [panelOpen, setPanelOpen] = useState(true);
  // Frise : scope = null (livre entier) ou { from, to, bookmark } ; résumés de chapitres pour la colonne de gauche.
  const [bookChapters, setBookChapters] = useState([]);
  const [scope, setScope] = useState(null);
  const [bookmark, setBookmark] = useState(false);
  const [summaries, setSummaries] = useState(null);
  useEffect(() => {
    api.timeline(work.id).then((d) => setBookChapters(d.chapters)).catch(() => {});
    api.chapters(work.id).then(setSummaries).catch(() => {});
  }, [work.id]);
  const scopeParams = scope ? { chapter_from: scope.from, chapter_to: scope.to } : {};

  // --- Mon exploration : carte du lecteur (serveur) + gestes de la session pas encore envoyés -------
  const [mapOn, setMapOn] = useState(true);
  const [explo, setExplo] = useState(null);
  const [session, setSession] = useState(() => new Set());
  const [pinEntity, setPinEntity] = useState(null);
  const tracker = useRef(null);
  const mapTimer = useRef(null);
  const loadMap = useCallback(() => {
    clearTimeout(mapTimer.current);
    mapTimer.current = setTimeout(() => api.exploration(work.id).then(setExplo).catch(() => {}), 300);
  }, [work.id]);
  useEffect(() => {
    tracker.current = createTracker(work.id, loadMap);
    setSession(new Set());
    loadMap();
    return () => tracker.current?.dispose();
  }, [work.id]); // eslint-disable-line
  const track = (event) => tracker.current?.track(event);
  // Une question posée est journalisée par le serveur : la carte est rechargée après chaque réponse.
  useEffect(() => { if (chatResult && !chatResult.reveal) loadMap(); }, [chatResult]); // eslint-disable-line
  const changeScope = (next) => {
    setScope(next);
    if (next) track({ kind: "chapters_viewed", chapter_from: next.bookmark ? undefined : next.from, chapter_to: next.to });
  };

  const nodes = useRef(new Map());
  const edges = useRef(new Map());
  const sim = useRef(null);
  const svgRef = useRef(null);
  const drag = useRef(null);
  const raf = useRef(0);

  const params = useCallback((extra = {}) => ({ types: [...types].join(","), min_confidence: minConf, ...scopeParams, ...extra }),
                             [types, minConf, scope]); // eslint-disable-line
  const fitted = useRef(false);

  const redraw = () => {
    if (raf.current) return;
    raf.current = requestAnimationFrame(() => { raf.current = 0; setFrame((f) => f + 1); });
  };

  // Fusionne des nœuds et des liens dans le graphe affiché (en gardant les positions existantes).
  const merge = useCallback((newNodes, newEdges, around = null) => {
    let added = 0;
    let links = 0;
    newEdges.forEach((e) => { if (!edges.current.has(e.id)) links += 1; });
    newNodes.forEach((n) => {
      if (nodes.current.has(n.id)) return;
      added += 1;
      const anchor = around && nodes.current.get(around);
      nodes.current.set(n.id, { ...n, x: (anchor?.x ?? 0) + (Math.random() - 0.5) * 60, y: (anchor?.y ?? 0) + (Math.random() - 0.5) * 60 });
    });
    newEdges.forEach((e) => edges.current.set(e.id, e));
    restart();
    return { added, links };
  }, []);

  // Cadre la vue sur les entités affichées (après stabilisation, ou sur demande).
  const fit = () => {
    const el = svgRef.current;
    const ns = [...nodes.current.values()];
    if (!el || ns.length === 0) return;
    const xs = ns.map((n) => n.x), ys = ns.map((n) => n.y);
    const [x0, x1, y0, y1] = [Math.min(...xs), Math.max(...xs), Math.min(...ys), Math.max(...ys)];
    const k = Math.min(1.6, Math.max(0.55, Math.min(el.clientWidth / (x1 - x0 + 160), el.clientHeight / (y1 - y0 + 120))));
    setView({ k, x: -((x0 + x1) / 2) * k, y: -((y0 + y1) / 2) * k });
  };

  const restart = () => {
    const ns = [...nodes.current.values()];
    const ls = [...edges.current.values()]
      .filter((e) => nodes.current.has(e.source?.id ?? e.source) && nodes.current.has(e.target?.id ?? e.target))
      .map((e) => ({ ...e, source: e.source?.id ?? e.source, target: e.target?.id ?? e.target }));
    sim.current?.stop();
    sim.current = forceSimulation(ns)
      .force("link", forceLink(ls).id((d) => d.id).distance(110).strength(0.25))
      .force("charge", forceManyBody().strength(-320))
      .force("center", forceCenter(0, 0).strength(0.04))
      // Rappel doux vers le centre : les entités sans lien visible ne s'éloignent pas hors de l'écran.
      .force("x", forceX(0).strength(0.07))
      .force("y", forceY(0).strength(0.07))
      .force("collide", forceCollide((d) => radius(d) + 14))
      .alpha(0.9)
      .alphaDecay(0.045) // stabilisation plus rapide (≈ 1,5 s)
      .on("tick", () => {
        redraw();
        // Premier cadrage dès que la disposition est grossièrement stable (pas d'attente de la fin).
        if (!fitted.current && sim.current.alpha() < 0.25) { fitted.current = true; fit(); }
      })
      .on("end", fit);
  };

  // Recharge la vue depuis le serveur avec les filtres courants. Les liens sont demandés SANS seuil de
  // confiance (jusqu'à 400) : le curseur « Confiance min. » et « Liens affichés » filtrent ensuite
  // instantanément côté navigateur. Les entités déjà présentes gardent leur position.
  const loadInitial = useCallback(async ({ reset = false } = {}) => {
    setLoading(true);
    setError(null);
    try {
      const data = await api.graph(work.id, { types: [...types].join(","), nodes: initialNodes, edges: 400, min_confidence: 0, ...scopeParams });
      const previous = reset ? new Map() : nodes.current;
      nodes.current = new Map(data.nodes.filter((n) => previous.has(n.id)).map((n) => [n.id, previous.get(n.id)]));
      edges.current = new Map();
      setTypeCounts(data.types);
      if (reset || !nodes.current.has(selected)) { setSelected(null); setDetails(null); }
      fitted.current = false;
      merge(data.nodes, data.edges);
    } catch (e) {
      setError(e.message);
    } finally {
      setLoading(false);
    }
  }, [work.id, types, initialNodes, merge, selected, scope]); // eslint-disable-line

  // Rechargement automatique (anti-rebond 350 ms) quand les types ou le nombre d'entités changent.
  useEffect(() => {
    const timer = setTimeout(() => loadInitial(), 350);
    return () => clearTimeout(timer);
  }, [work.id, types, initialNodes, scope]); // eslint-disable-line
  useEffect(() => () => sim.current?.stop(), []);

  const select = async (id, { expand = false, silent = false } = {}) => {
    setSelected(id);
    if (!silent) {
      track({ kind: expand ? "entity_expanded" : "entity_opened", entity_id: id });
      setSession((s) => (s.has(id) ? s : new Set(s).add(id)));
    }
    try {
      const data = await api.entity(work.id, id, params({ limit: expandLimit }));
      setDetails(data);
      if (expand) {
        fitted.current = true;
        const { added, links } = merge([data.entity, ...data.nodes].map((n) => ({ id: n.id, name: n.name, type: n.type, mentions: n.mentions })), data.edges, id);
        setNotice(`${data.entity.name} développé : +${added} entité(s), +${links} lien(s)` +
                  (added === 0 && links === 0 ? " — ses meilleurs voisins sont déjà affichés ; augmentez « Voisins par développement » ou ajoutez des types." : ""));
      }
    } catch (e) {
      setError(e.message);
    }
  };

  // Réponse du chat : surligne les entités reconnues et les faits ; « reveal » les ajoute au graphe si absents.
  useEffect(() => {
    if (!chatResult?.reveal) return;
    const cited = new Set(citedFactLabels(chatResult.res));
    const ids = new Set([...chatResult.res.entities.map((e) => e.entity_id),
      ...chatResult.res.facts.filter((f) => cited.has(f.label)).flatMap((f) => [f.subject_id, f.object_id])]);
    ids.forEach((id) => { if (!nodes.current.has(id)) select(id, { expand: true, silent: true }); });
  }, [chatResult]); // eslint-disable-line

  // Surlignage jaune = entités reconnues dans la QUESTION + faits [F…] réellement CITÉS dans la réponse
  // (et non tous les faits transmis au modèle, qui incluent les meilleurs liens du personnage principal).
  const highlight = useMemo(() => {
    const res = chatResult?.res;
    if (!res) return { nodes: new Set(), edges: new Set(), names: [] };
    const cited = new Set(citedFactLabels(res));
    const facts = res.facts.filter((f) => cited.has(f.label));
    const ids = new Set([...res.entities.map((e) => e.entity_id), ...facts.flatMap((f) => [f.subject_id, f.object_id])]);
    // Noms dédoublonnés par entité (l'alias de la question et le nom du fait désignent la même entité).
    const factNames = new Map(facts.flatMap((f) => [[f.subject_id, f.subject], [f.object_id, f.object]]));
    const names = [...ids].map((id) => nodes.current.get(id)?.name || factNames.get(id)
                                  || res.entities.find((e) => e.entity_id === id)?.alias).filter(Boolean);
    return { nodes: ids, edges: new Set(facts.map((f) => f.relation_id)), names };
  }, [chatResult]);

  // Une question envoyée : la fiche d'entité se ferme pour laisser la place à la réponse.
  useEffect(() => {
    if (chatResult && !chatResult.reveal) { setDetails(null); setSelected(null); }
  }, [chatResult]);

  // Liens visibles : types filtrés, confiance minimale, puis les `maxEdges` plus sûrs, regroupés par paire.
  const visibleNodes = [...nodes.current.values()].filter((n) => types.has(n.type));
  const visibleIds = new Set(visibleNodes.map((n) => n.id));
  const pairs = new Map();
  [...edges.current.values()]
    .map((e) => ({ ...e, s: e.source?.id ?? e.source, t: e.target?.id ?? e.target }))
    .filter((e) => visibleIds.has(e.s) && visibleIds.has(e.t) && e.confidence >= minConf)
    .sort((a, b) => b.confidence - a.confidence)
    .slice(0, maxEdges)
    .forEach((e) => {
      const key = [e.s, e.t].sort().join("-");
      const pair = pairs.get(key) || { key, s: e.s, t: e.t, items: [] };
      pair.items.push(e);
      pairs.set(key, pair);
    });
  const availableEdges = [...edges.current.values()].filter((e) => {
    const a = e.source?.id ?? e.source, b = e.target?.id ?? e.target;
    return visibleIds.has(a) && visibleIds.has(b) && e.confidence >= minConf;
  }).length;
  const shownByType = {};
  visibleNodes.forEach((n) => { shownByType[n.type] = (shownByType[n.type] || 0) + 1; });
  const degree = {};
  pairs.forEach((p) => { degree[p.s] = (degree[p.s] || 0) + 1; degree[p.t] = (degree[p.t] || 0) + 1; });

  // Carte du lecteur : entités visitées (serveur + session), frontière, liens parcourus, fil d'Ariane, épingles.
  const visitedSet = new Set([...(explo?.visited || []).map((v) => v.id), ...session]);
  const frontierSet = new Set((explo?.frontier || []).map((f) => f.id).filter((id) => !visitedSet.has(id)));
  const trod = new Map((explo?.traversed || []).map((t) => [t.id, t.count]));
  const pins = new Map((explo?.visited || []).filter((v) => v.questions > 0).map((v) => [v.id, v.questions]));
  const trail = (explo?.trail || []).slice(-12).filter((t) => nodes.current.has(t.id) && visibleIds.has(t.id));
  const fog = mapOn && explo;
  const stats = explo?.stats;
  const pct = (a, b) => (b ? Math.round((100 * a) / b) : 0);
  const showMine = () => {
    if (!explo) return;
    fitted.current = false;
    const add = [...explo.visited, ...explo.frontier.slice(0, 15)].filter((n) => n.name && types.has(n.type));
    const { added } = merge(add, explo.traversed);
    setNotice(`Mon exploration : +${added} entité(s) affichée(s) (visitées et à découvrir).`);
  };
  const pinQuestions = pinEntity ? (explo?.questions || []).filter((q) => q.entity_ids.includes(pinEntity)) : [];
  const openQuestion = (q) => (q.available && onReopen ? onReopen(q.message_id) : onAsk(q.question));

  // Navigation : glisser le fond (déplacement), molette (zoom), glisser un nœud (le fixer).
  const toWorld = (evt) => {
    const rect = svgRef.current.getBoundingClientRect();
    return { x: (evt.clientX - rect.left - rect.width / 2 - view.x) / view.k, y: (evt.clientY - rect.top - rect.height / 2 - view.y) / view.k };
  };
  const onWheel = (evt) => {
    evt.preventDefault();
    const k = Math.min(3, Math.max(0.3, view.k * (evt.deltaY < 0 ? 1.1 : 0.9)));
    setView((v) => ({ ...v, k }));
  };
  useEffect(() => {
    const el = svgRef.current;
    el?.addEventListener("wheel", onWheel, { passive: false });
    return () => el?.removeEventListener("wheel", onWheel);
  });
  const onPointerDown = (evt, node = null) => {
    evt.stopPropagation();
    svgRef.current.setPointerCapture(evt.pointerId);
    drag.current = node ? { node, moved: false } : { pan: true, x: evt.clientX - view.x, y: evt.clientY - view.y };
  };
  const onPointerMove = (evt) => {
    const d = drag.current;
    if (!d) return;
    if (d.pan) { setView((v) => ({ ...v, x: evt.clientX - d.x, y: evt.clientY - d.y })); return; }
    const p = toWorld(evt);
    d.moved = true;
    d.node.fx = p.x;
    d.node.fy = p.y;
    sim.current?.alphaTarget(0.2).restart();
  };
  const onPointerUp = () => {
    const d = drag.current;
    drag.current = null;
    sim.current?.alphaTarget(0);
    if (d?.node && !d.moved) select(d.node.id);
  };

  const node = (id) => nodes.current.get(id);
  const ent = details?.entity;
  const maxChapter = Math.max(1, ...(ent?.chapters || []).map((c) => c.mentions));

  return (
    <div className={`graph-pane ${panelOpen ? "panel-open" : ""}`}>
      <header className="graph-header">
      <div className="graph-status">
        <button className="small" onClick={() => setPanelOpen((o) => !o)} title="Afficher ou masquer les filtres">
          {panelOpen ? "Filtres ▸" : "◂ Filtres"}
        </button>
        <span className="muted small">
          {loading ? "Chargement…" : `${visibleNodes.length} entités · ${pairs.size} liens · ${scopeLabel(scope, bookChapters)}`}
          {highlight.nodes.size > 0 && ` · cerclés en jaune : ${highlight.names.slice(0, 6).join(", ")}${highlight.names.length > 6 ? "…" : ""} (question et faits cités dans la réponse)`}
        </span>
        {fog && stats && (
          <span className="muted small explo-mini" title="Mon exploration : part des personnages ouverts ou cités par mes questions">
            exploré : {pct(stats.characters_visited, stats.characters_total)} % des personnages · {stats.chapters_touched}/{stats.chapters_total} chapitres
          </span>
        )}
        <button className="small" onClick={fit}>Recentrer</button>
      </div>
      {!loading && visibleNodes.length > 0 && pairs.size === 0 && (
        <div className="notice small">
          Aucun lien entre ces entités avec ces filtres : les relations du graphe partent presque toutes d'un personnage.
          Cochez « Personnages », baissez la confiance minimale, ou cliquez une entité puis « Développer ».
        </div>
      )}
      {notice && <div className="notice small">{notice} <button className="link" onClick={() => setNotice(null)}>ok</button></div>}
      {error && <p className="error">{error}</p>}
      <BookStrip chapters={bookChapters} scope={scope} bookmark={bookmark}
                 coverage={fog ? explo.chapters : null}
                 onBookmark={(on) => { setBookmark(on); changeScope(on && scope ? { from: (bookChapters.find((c) => !c.preamble) || bookChapters[0])?.position ?? 0, to: scope.to, bookmark: true } : on ? scope : null); }}
                 onChange={changeScope} />
      </header>
      {scope && !scope.bookmark && scope.from === scope.to && summaries && document.getElementById("chapter-slot") && (() => {
        const chapter = summaries.chapters.find((c) => c.position === scope.from);
        if (!chapter) return null;
        return createPortal(
          <aside className="card chapter-card">
            <div className="entity-head">
              <div><strong>Chapitre {chapter.title}</strong><div className="muted small">résumé [C{chapter.position}] · {chapter.episodes.length} épisode(s)</div></div>
              <button onClick={() => changeScope(null)}>×</button>
            </div>
            <div className="ask-entity">
              <button className="suggest" onClick={() => onAsk(`Que se passe-t-il dans le chapitre ${chapter.title} ?`)}>Que se passe-t-il dans le chapitre {chapter.title} ?</button>
            </div>
            {chapter.summary ? <SummaryBody summary={chapter.summary} /> : <p className="muted">Pas de résumé.</p>}
            {chapter.episodes.length > 0 && (
              <details><summary className="small">Épisodes du chapitre</summary>
                {chapter.episodes.map((m) => <p key={m.id} className="small"><b className="muted">p. {m.pages}</b> {m.content}</p>)}
              </details>
            )}
          </aside>,
          document.getElementById("chapter-slot")
        );
      })()}

      <aside className="graph-panel" hidden={!panelOpen}>
        <h4>Mon exploration</h4>
        <label className="small explo-toggle">
          <input type="checkbox" checked={mapOn} onChange={(e) => setMapOn(e.target.checked)} /> Afficher ma carte de lecture
        </label>
        {stats && (
          <div className="explo-stats small">
            {[["Personnages", stats.characters_visited, stats.characters_total],
              ["Entités", stats.entities_visited, stats.entities_total],
              ["Relations", stats.relations_traversed, stats.relations_total],
              ["Chapitres", stats.chapters_touched, stats.chapters_total]].map(([label, a, b]) => (
              <div key={label} className="explo-row">
                <span>{label}</span><b>{a}/{b}</b>
                <i><em style={{ width: `${pct(a, b)}%` }} /></i>
              </div>
            ))}
            <div className="muted">{stats.questions} question(s) posée(s) · {explo.events} geste(s) enregistrés</div>
          </div>
        )}
        {fog && (
          <div className="explo-legend small">
            <span><i className="lg visited" /> visité</span>
            <span><i className="lg frontier" /> à découvrir</span>
            <span><i className="lg fog" /> pas encore exploré</span>
            <span><i className="lg trod" /> lien parcouru</span>
            <span><i className="lg pin">?</i> question posée</span>
          </div>
        )}
        {explo && explo.visited.length > 0 && (
          <button className="small" onClick={showMine}>Afficher mes entités explorées</button>
        )}
        {explo && explo.questions.length > 0 && (
          <details className="explo-questions" open={!!pinEntity}>
            <summary className="small">
              {pinEntity ? `Questions sur ${nodes.current.get(pinEntity)?.name || "cette entité"} (${pinQuestions.length})` : `Mes questions (${explo.questions.length})`}
              {pinEntity && <button className="link" onClick={(e) => { e.preventDefault(); setPinEntity(null); }}>toutes</button>}
            </summary>
            {(pinEntity ? pinQuestions : explo.questions).slice(0, 15).map((q) => (
              <button key={q.message_id} className="suggest small" onClick={() => openQuestion(q)}
                      title={q.available ? "Rouvrir la réponse conservée (gratuit)" : "Reposer la question"}>
                {q.question}{q.cached ? " · conservée" : ""}
              </button>
            ))}
          </details>
        )}
        <h4>Types d'entités</h4>
        <div className="type-filters">
          {Object.keys(TYPE_COLORS).map((t) => (
            <label key={t} className={types.has(t) ? "on" : ""}>
              <input type="checkbox" checked={types.has(t)}
                     onChange={() => setTypes((s) => { const n = new Set(s); n.has(t) ? n.delete(t) : n.add(t); return n.size ? n : s; })} />
              <i style={{ background: TYPE_COLORS[t] }} /> {TYPE_LABELS[t]}
              <small>{types.has(t) ? `${shownByType[t] || 0} / ` : ""}{typeCounts[t] ?? ""}</small>
            </label>
          ))}
        </div>
        <p className="muted small">Affichées / total. Les entités les plus mentionnées des types cochés sont chargées en premier.</p>
        <h4>Affichage</h4>
        <div className="sliders">
          <label>Entités chargées <b>{initialNodes}</b>
            <input type="range" min="5" max="150" step="5" value={initialNodes} onChange={(e) => setInitialNodes(+e.target.value)} /></label>
          <label>Liens affichés <b>{Math.min(maxEdges, availableEdges)}</b> <small>/ {availableEdges} disponibles</small>
            <input type="range" min="5" max="400" step="5" value={maxEdges} onChange={(e) => setMaxEdges(+e.target.value)} /></label>
          <label>Confiance min. <b>{minConf}</b>
            <input type="range" min="0" max="95" step="5" value={minConf} onChange={(e) => setMinConf(+e.target.value)} /></label>
          <label>Voisins par développement <b>{expandLimit}</b>
            <input type="range" min="1" max="20" value={expandLimit} onChange={(e) => setExpandLimit(+e.target.value)} /></label>
        </div>
        <button className="small" onClick={() => loadInitial({ reset: true })} disabled={loading}>Réinitialiser la vue</button>
        <h4>Navigation</h4>
        <p className="muted small">Clic : fiche de l'entité · « Développer » : ajoute ses voisins · glisser le fond : déplacer · molette : zoom · glisser un nœud : le fixer. Un « · » après un nom : aucun lien visible avec les filtres actuels.</p>
      </aside>

      <div className="graph-stage">
        <svg ref={svgRef} className="graph-svg" onPointerDown={(e) => onPointerDown(e)} onPointerMove={onPointerMove} onPointerUp={onPointerUp}>
          <g style={{ "--label": `${Math.min(15, 11 / view.k)}px` }} transform={`translate(${(svgRef.current?.clientWidth || 800) / 2 + view.x},${(svgRef.current?.clientHeight || 600) / 2 + view.y}) scale(${view.k})`}>
            {[...pairs.values()].map((p) => {
              const a = node(p.s), b = node(p.t);
              if (!a || !b) return null;
              const hot = p.items.some((e) => highlight.edges.has(e.id));
              const near = selected && (p.s === selected || p.t === selected);
              const dim = selected && !near && !hot;
              const passes = fog ? Math.max(0, ...p.items.map((e) => trod.get(e.id) || 0)) : 0;
              const mapClass = fog ? (passes > 0 ? "trod" : "unseen") : "";
              // Épaisseur fine et bornée : 0,8 px + 0,35 px par relation supplémentaire (max 2,2 px) ;
              // un lien parcouru s'épaissit avec le nombre de passages (max 4 px).
              const width = passes > 0 ? Math.min(4, 1.8 + 0.6 * passes) : Math.min(2.2, 0.8 + 0.35 * (p.items.length - 1));
              return (
                <g key={p.key} className={`edge ${hot ? "hot" : ""} ${near ? "near" : ""} ${dim ? "dim" : ""} ${mapClass}`}
                   onPointerEnter={() => setHoverEdge(p.key)} onPointerLeave={() => setHoverEdge(null)}
                   onPointerDown={(e) => e.stopPropagation()}
                   onClick={() => track({ kind: "relation_opened", relation_id: p.items[0].id, payload: { source: "graph" } })}>
                  <line x1={a.x} y1={a.y} x2={b.x} y2={b.y} strokeWidth={width / Math.max(view.k, 0.6)} />
                  <line className="hit" x1={a.x} y1={a.y} x2={b.x} y2={b.y} />
                  {(hoverEdge === p.key || (hot && !selected)) && (
                    <text x={(a.x + b.x) / 2} y={(a.y + b.y) / 2} textAnchor="middle">
                      {[...new Set(p.items.map((e) => e.label))].join(" · ")}
                    </text>
                  )}
                </g>
              );
            })}
            {fog && trail.length > 1 && (
              <g className="trail">
                <polyline points={trail.map((t) => `${node(t.id).x},${node(t.id).y}`).join(" ")} />
              </g>
            )}
            {visibleNodes.map((n) => {
              const r = radius(n);
              const showLabel = visibleNodes.length <= 80 || r > 14 || n.id === selected || n.id === hover || highlight.nodes.has(n.id) || view.k > 1.4;
              return (
                <g key={n.id} transform={`translate(${n.x},${n.y})`}
                   className={`node ${n.id === selected ? "sel" : ""} ${highlight.nodes.has(n.id) ? "hot" : ""} ${fog ? (visitedSet.has(n.id) ? "visited" : frontierSet.has(n.id) ? "frontier" : "unseen") : ""}`}
                   onPointerDown={(e) => onPointerDown(e, n)} onPointerEnter={() => setHover(n.id)} onPointerLeave={() => setHover(null)}
                   onDoubleClick={() => select(n.id, { expand: true })}>
                  {fog && frontierSet.has(n.id) && <circle className="ring" r={r + 4} />}
                  <circle r={r} fill={TYPE_COLORS[n.type]} />
                  {showLabel && <text y={r + 13} textAnchor="middle">{n.name}{degree[n.id] ? "" : " ·"}</text>}
                  {fog && trail.some((t) => t.id === n.id) && (
                    <text className="step" x={-r - 3} y={-r + 2} textAnchor="end">
                      {trail.filter((t) => t.id === n.id).map((t) => t.step).slice(-2).join(",")}
                    </text>
                  )}
                  {fog && pins.has(n.id) && (
                    <g className="pin" transform={`translate(${r * 0.8},${-r * 0.8})`}
                       onPointerDown={(e) => e.stopPropagation()}
                       onClick={(e) => { e.stopPropagation(); setPinEntity(n.id); setPanelOpen(true); }}>
                      <title>{pins.get(n.id)} question(s) posée(s) : clic pour les rouvrir</title>
                      <circle r={7} />
                      <text y={3.5} textAnchor="middle">?</text>
                    </g>
                  )}
                </g>
              );
            })}
          </g>
        </svg>

        {ent && document.getElementById("entity-slot") && createPortal(
          // Fiche affichée dans la colonne du chat (sous la saisie) : le graphe reste entièrement visible.
          <aside className="entity-card card">
            <div className="entity-head">
              <div>
                <i style={{ background: TYPE_COLORS[ent.type] }} /> <strong>{ent.name}</strong>
                <div className="muted small">{TYPE_LABELS[ent.type]} · {ent.mentions} mentions · {ent.degree} relations au total</div>
              </div>
              <button onClick={() => { setDetails(null); setSelected(null); }}>×</button>
            </div>
            <div className="entity-actions">
              <button className="primary small" onClick={() => select(ent.id, { expand: true })}>Développer (+{expandLimit} liens)</button>
              <button className="small" onClick={() => { nodes.current.delete(ent.id); setDetails(null); setSelected(null); restart(); }}>Masquer</button>
            </div>
            {(() => {
              const best = details.edges[0];
              const partnerId = best && (best.source === ent.id ? best.target : best.source);
              const partner = details.nodes.find((x) => x.id === partnerId);
              return (
                <div className="ask-entity">
                  <div className="muted small">Demander au chat :</div>
                  {questionsFor(ent, partner).map((text) => (
                    <button key={text} className="suggest" onClick={() => onAsk(text)}>{text}</button>
                  ))}
                </div>
              );
            })()}
            {details.questions?.length > 0 && (
              <div className="resolved">
                <div className="muted small">Questions déjà résolues sur {ent.name} (réponse conservée, gratuite) :</div>
                {details.questions.map((q) => (
                  <button key={q.question} className="suggest small" onClick={() => onAsk(q.question)}
                          title={q.mine ? "Vous avez déjà posé cette question" : `Déjà resservie ${q.reuses} fois à d'autres lecteurs`}>
                    {q.question} <span className="muted">{q.mine ? "· déjà posée" : `· ${q.reuses + 1} lecteurs`}</span>
                  </button>
                ))}
              </div>
            )}
            {ent.description && <p className="small">{ent.description}</p>}
            {ent.aliases.length > 0 && <p className="small"><b>Alias :</b> {ent.aliases.map((a) => a.alias).join(", ")}</p>}
            {ent.chapters.length > 0 && (() => {
              // Le préambule (table des matières) ne compte pas comme une apparition dans le récit.
              const present = ent.chapters.filter((c) => c.mentions > 0 && !c.preamble);
              const first = present[0], last = present[present.length - 1];
              return (
                <div className="timeline-strip">
                  <div className="muted small">
                    Présence au fil du roman : une barre par chapitre, dans l'ordre (hauteur = nombre de mentions)
                  </div>
                  <div className="chapter-bars">
                    {ent.chapters.map((c) => (
                      <span key={c.position} className={`${c.mentions ? "" : "empty"} ${scope && c.position >= scope.from && c.position <= scope.to ? "in-scope" : ""} ${c.preamble ? "preamble" : ""}`}
                            title={`Chapitre ${c.title} : ${c.mentions} mention(s) — clic : explorer ce chapitre`}
                            onClick={() => changeScope({ from: c.position, to: c.position })}
                            style={{ height: c.mentions ? `${4 + (26 * c.mentions) / maxChapter}px` : "2px" }} />
                    ))}
                  </div>
                  <div className="axis small muted">
                    <span>début</span>
                    {first && <span>1re apparition : ch. {first.title} · dernière : ch. {last.title} · présent dans {present.length}/{ent.chapters.filter((c) => !c.preamble).length} chapitres</span>}
                    <span>fin</span>
                  </div>
                </div>
              );
            })()}
            <h4>Meilleurs liens</h4>
            <ul className="links">
              {details.edges.map((e) => {
                const other = e.source === ent.id ? e.target : e.source;
                const otherNode = details.nodes.find((n) => n.id === other);
                return (
                  <li key={e.id}>
                    {e.source === ent.id ? <>— <b>{e.label}</b> → {otherNode?.name}</> : <>{otherNode?.name} — <b>{e.label}</b> →</>}
                    <span className="muted"> ({e.confidence})</span>
                    {e.quotes[0] && (
                      <button className="quote" onClick={() => {
                        track({ kind: "relation_opened", relation_id: e.id, payload: { source: "preuve" } });
                        track({ kind: "passage_opened", chunk_id: e.quotes[0].chunk_id, payload: { source: "preuve" } });
                        onOpen({ kind: "chunk", chunkId: e.quotes[0].chunk_id, label: "Preuve", quote: e.quotes[0].text });
                      }}>
                        « {e.quotes[0].text.replace(/\s+/g, " ").slice(0, 110)} »
                      </button>
                    )}
                  </li>
                );
              })}
            </ul>
          </aside>,
          document.getElementById("entity-slot")
        )}
      </div>
    </div>
  );
}
