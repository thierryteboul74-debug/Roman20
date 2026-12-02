import React from "react";

// Frise du livre : une barre par chapitre, dans l'ordre (hauteur = entités distinctes mentionnées).
//  - clic : ce chapitre seul ; Maj + clic : plage depuis le chapitre déjà choisi ;
//  - mode « marque-page » : un clic choisit « du début jusqu'à ce chapitre » (ce que le lecteur a lu).
// scope = null (tout le livre) ou { from, to, bookmark }.
export function scopeLabel(scope, chapters) {
  if (!scope) return "Tout le livre";
  const title = (p) => chapters.find((c) => c.position === p)?.title ?? p;
  if (scope.bookmark) return `Marque-page : du chapitre ${title(scope.from)} au chapitre ${title(scope.to)}`;
  if (scope.from === scope.to) return `Chapitre ${title(scope.from)}`;
  return `Chapitres ${title(scope.from)} → ${title(scope.to)}`;
}

export default function BookStrip({ chapters, scope, onChange, bookmark, onBookmark }) {
  if (!chapters.length) return null;
  const max = Math.max(1, ...chapters.map((c) => c.entities));
  // Premier VRAI chapitre : le préambule (page de titre, table des matières) dévoile toute l'intrigue.
  const start = (chapters.find((c) => !c.preamble) || chapters[0]).position;
  const inScope = (p) => scope && p >= scope.from && p <= scope.to;

  const pick = (chapter, evt) => {
    const p = chapter.position;
    if (bookmark) return onChange({ from: start, to: Math.max(p, start), bookmark: true });
    if (evt.shiftKey && scope && !scope.bookmark) {
      return onChange({ from: Math.min(scope.from, p), to: Math.max(scope.to, p) });
    }
    if (scope && scope.from === p && scope.to === p) return onChange(null); // re-clic : retour au livre entier
    return onChange({ from: p, to: p });
  };

  return (
    <div className="book-strip">
      <div className="book-strip-head">
        <strong className="small">{scopeLabel(scope, chapters)}</strong>
        <label className="small bookmark-toggle" title="Ne montrer que ce que le lecteur a déjà lu">
          <input type="checkbox" checked={bookmark} onChange={(e) => onBookmark(e.target.checked)} /> Mode marque-page
        </label>
        {scope && <button className="link small" onClick={() => onChange(null)}>tout le livre</button>}
      </div>
      <div className={`book-bars ${scope ? "scoped" : ""}`}>
        {chapters.map((c) => (
          <button key={c.position} className={`book-bar ${inScope(c.position) ? "on" : ""} ${c.preamble ? "preamble" : ""}`}
                  title={c.preamble ? "Préambule (page de titre, table des matières) : exclu du marque-page, car il annonce toute l'intrigue"
                                    : `Chapitre ${c.title} : ${c.entities} entités, ${c.relations} relations`}
                  onClick={(e) => pick(c, e)}>
            <span style={{ height: `${10 + (34 * c.entities) / max}px` }} />
          </button>
        ))}
      </div>
      <div className="axis small muted">
        <span>début</span>
        <span>{bookmark ? "Clic : « j'en suis à ce chapitre »" : "Clic : un chapitre · Maj + clic : une plage · re-clic : tout le livre"}</span>
        <span>fin</span>
      </div>
    </div>
  );
}
