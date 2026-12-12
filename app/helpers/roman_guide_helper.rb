# Roman, le guide : le texte d'aide de chaque page (bulle ouverte par un clic sur le compagnon).
# Une page = une clé « controleur#action » :
#   title : le nom de la page ; intro : à quoi elle sert, en une phrase ;
#   items : 3 actions au maximum, chacune avec « comment faire » (où cliquer, ce qui se passe ensuite) ;
#     target (facultatif) : sélecteur CSS de l'élément que « Montre-moi » éclaire (driver.js). Sans target, ou si
#     l'élément est absent de la page, la bulle de l'étape s'affiche au centre de l'écran ;
#     try (facultatif) : la manipulation à faire soi-même sur l'élément éclairé ; « Montre-moi » attend le clic
#     avant de passer à l'étape suivante. Seulement pour une action qui reste sur la page (ouvrir, choisir…).
#     « {name} » y est remplacé par le nom de l'élément éclairé (ex. le personnage choisi sur la carte) ;
#     pick (facultatif) : "largest", parmi les éléments trouvés, éclairer le plus grand ; "main_character", sur la
#       carte : le personnage le plus cité du livre (le héros, quel que soit le livre), recentré à l'écran ;
#     open (facultatif) : bouton qui ouvre un menu ; « Montre-moi » l'ouvre lui-même et éclaire le menu (target),
#       pour qu'on voie et choisisse directement (liste des personnages, anti-spoiler, points de départ) ;
#       opened (facultatif) : l'élément dont la visibilité dit si le menu est déjà ouvert (par défaut : target) ;
#     un envoi de formulaire dans l'élément éclairé (Entrée, bouton d'envoi) compte aussi comme geste réussi ;
#     done_on (facultatif) : le geste n'est réussi qu'en appuyant sur ce sous-élément (ex. un personnage dans la
#     liste qui s'ouvre), pour laisser le temps de choisir avant de passer à l'étape suivante.
#     optional: true (facultatif) : l'étape n'apparaît que si son élément est à l'écran (ex. selon l'onglet ouvert) ;
#     side / align (facultatifs) : où poser la bulle autour de l'élément (top, right, bottom, left / start, center,
#     end), pour qu'elle laisse voir ce qui s'ouvre après le geste et les boutons des étapes suivantes.
#   how dit ce que l'on y gagne, try dit le geste : les deux ne se répètent pas.
#   Pages ayant plus de 3 actions : quand chaque action mérite sa propre explication (ex. qui te répond).
# Les mots reprennent ceux affichés à l'écran, pour que le lecteur les retrouve facilement.
module RomanGuideHelper
  PAGES = {
    # ---------- Livres
    "books#index" => {
      title: "Ta bibliothèque",
      intro: "Ici sont rangés tous les livres que tu as ajoutés. C'est ton point de départ.",
      items: [
        { what: "Ouvrir un livre", how: "Clique sur sa couverture : tu arrives sur sa page, d'où tu peux discuter, explorer ou changer l'histoire.",
          target: ".bookshelf__stage, .library-empty", side: "bottom", align: "center" },
        { what: "Retrouver un livre", how: "Tape un titre ou un auteur dans « Rechercher dans ma bibliothèque… », ou change l'ordre avec le tri.",
          target: "input[placeholder^='Rechercher dans ma bibliothèque']", side: "bottom", align: "start" },
        { what: "Ajouter des livres", how: "Le Catalogue propose les livres déjà prêts. Tu peux aussi importer ton propre PDF.",
          target: "a.btn[href$='/books/catalogue'], a.bookshelf__add-button", side: "bottom", align: "end" }
      ]
    },
    "books#catalogue" => {
      title: "Le catalogue",
      intro: "Tous les livres disponibles sur Roman 2.0, prêts à être lus et discutés.",
      items: [
        { what: "Chercher un livre", how: "Tape un titre, un auteur ou un genre dans la barre de recherche : la liste se filtre aussitôt." },
        { what: "L'ajouter à ta bibliothèque", how: "Utilise le bouton d'ajout sur la carte du livre. Tu le retrouveras ensuite dans ta Bibliothèque." },
        { what: "Découvrir un livre", how: "Clique sur sa couverture pour lire son résumé avant de te lancer." }
      ]
    },
    "books#new" => {
      title: "Importer un livre",
      intro: "Ajoute un livre qui n'est pas dans le catalogue, à partir de son fichier PDF.",
      items: [
        { what: "Déposer ton PDF", how: "Choisis le fichier du livre sur ton ordinateur, puis valide." },
        { what: "Laisser Roman le lire", how: "Roman découpe le livre, repère les personnages, les lieux et résume les chapitres. Cela prend quelques minutes." },
        { what: "Suivre l'avancement", how: "La page d'analyse montre chaque étape en direct. Tu peux la quitter et revenir plus tard." }
      ]
    },
    "books#analysis" => {
      title: "L'analyse du livre",
      intro: "Roman est en train de lire ce livre pour pouvoir en parler avec toi.",
      items: [
        { what: "Suivre la lecture", how: "Les compteurs avancent en direct : pages lues, chapitres trouvés, passages préparés." },
        { what: "Découvrir le livre en avance", how: "Le synopsis, les personnages, les lieux et les thèmes apparaissent au fil de l'analyse." },
        { what: "Commencer quand c'est prêt", how: "À la fin, le livre t'attend dans ta bibliothèque : ouvre-le pour poser tes questions." }
      ]
    },
    "books#show" => {
      title: "La fiche du livre",
      intro: "La présentation du livre : de quoi il parle et qui l'a écrit.",
      items: [
        { what: "Découvrir le livre", how: "Lis son résumé et ses informations : auteur, année, nombre de pages." },
        { what: "L'ajouter à ta bibliothèque", how: "Utilise le bouton de bibliothèque sous le titre. Le livre devient alors ton espace pour discuter et explorer." },
        { what: "En parler tout de suite", how: "Les boutons sous le résumé ouvrent une discussion ou « Changer l'histoire »." }
      ]
    },
    "books#universe" => {
      title: "Ton livre",
      intro: "La page de ton livre : sa présentation, puis trois façons de le vivre, et ton historique.",
      items: [
        { what: "Poser une question", how: "« Poser une nouvelle question » ouvre une discussion. Roman répond à partir du vrai texte du livre et montre ses sources.",
          target: ".door--chat", side: "top", align: "start" },
        { what: "Découvrir les personnages et les lieux", how: "« Explorer l'univers » ouvre une carte : qui est qui, où ça se passe, et ce qui relie chacun.",
          target: ".door--explorer", side: "top", align: "start" },
        { what: "Réécrire l'histoire", how: "« Imaginer une autre trajectoire » ouvre l'Explorer sur l'onglet « Et si… ? » : tu changes un événement ou une personnalité, et Roman écrit la suite avec toi.",
          target: ".door--what-if", side: "top", align: "start" }
      ]
    },
    "books#edit" => {
      title: "Modifier la fiche",
      intro: "Corrige les informations du livre affichées partout dans l'application.",
      items: [
        { what: "Corriger les informations", how: "Modifie le titre, l'auteur, l'année ou le résumé directement dans les champs." },
        { what: "Changer la couverture", how: "Charge une nouvelle image : elle remplace l'ancienne partout." },
        { what: "Enregistrer", how: "Le bouton en bas du formulaire. Rien ne change tant que tu n'as pas enregistré." }
      ]
    },
    "books#confirm_destroy" => {
      title: "Supprimer le livre",
      intro: "Attention : cette page sert à effacer définitivement le livre, pour tous les lecteurs.",
      items: [
        { what: "Vérifier ce qui sera effacé", how: "La liste montre tout ce qui disparaîtra : texte, résumés, conversations." },
        { what: "Confirmer", how: "Retape le titre du livre pour éviter une suppression par erreur." },
        { what: "Changer d'avis", how: "Reviens simplement en arrière : rien n'est supprimé tant que tu n'as pas confirmé." }
      ]
    },

    # ---------- Discuter
    "chats#show" => {
      title: "Discuter avec le livre",
      intro: "Pose tes questions au livre, et choisis la voix qui te répond.",
      items: [
        { what: "Poser une question", how: "Écris en bas de l'écran, puis appuie sur Entrée. Sous chaque réponse, « Sources » montre les passages du livre utilisés, avec leur chapitre et leur page.",
          target: "#message_form", side: "top", align: "center" },
        { what: "Écouter l'Auteur", how: "L'écrivain commente son œuvre avec du recul : ses intentions, ses choix, l'ensemble du livre.",
          target: ".persona-switch__option[title*='parle de son']", side: "bottom", align: "start", try: "Clique sur « Auteur »." },
        { what: "Écouter le Narrateur", how: "La voix qui raconte l'histoire : il en connaît tous les fils et te les déroule de l'intérieur.",
          target: ".persona-switch__option[title*='voit toute']", side: "bottom", align: "start", try: "Clique sur « Narrateur »." },
        { what: "Parler à un personnage", how: "La liste « Personnage » réunit ceux du livre : celui que tu choisis te répond à la première personne, avec ce qu'il sait à ce moment du récit.",
          target: ".persona-switch__character .persona-menu", open: ".persona-switch__character [data-bs-toggle='dropdown']",
          side: "left", align: "start", done_on: ".dropdown-item", try: "Choisis qui te répond dans la liste." },
        { what: "Activer l'anti-spoiler", how: "Indique le dernier chapitre lu : le Narrateur et les personnages gardent le secret de la suite. L'Auteur, lui, parle de toute son œuvre.",
          target: ".spoiler-guard .spoiler-menu", open: ".spoiler-guard [data-bs-toggle='dropdown']",
          side: "left", align: "start", done_on: ".spoiler-menu__form button, .spoiler-menu__switch", try: "Choisis ton dernier chapitre lu, puis valide." },
        { what: "Trouver l'inspiration", how: "« Suggestions », à côté de la saisie, propose des questions adaptées à ta conversation.",
          target: "[data-controller~='chat-suggestions']", side: "top", align: "end" }
      ]
    },
    "chats#show:alternative" => {
      title: "Changer l'histoire",
      intro: "Tu réécris le livre : Roman invente la suite avec les vrais personnages.",
      items: [
        { what: "Changer un événement", how: "L'issue d'un moment précis bascule, et tu découvres ses conséquences.",
          target: ".persona-switch__option[title*='un moment précis']", side: "bottom", align: "start", optional: true },
        { what: "Changer une personnalité", how: "Un trait de caractère change, et tout le récit se réorganise autour.",
          target: ".persona-switch__option[title*='trait de caractère']", side: "bottom", align: "start", optional: true },
        { what: "Écrire ton « et si… »", how: "Décris en bas de l'écran ce qui change : un choix, une rencontre, un caractère. « Suggestions » propose des suites possibles.",
          target: "#message_form", side: "top", align: "center" },
        { what: "Comparer avec le vrai livre", how: "Demande « Que se passe-t-il dans le vrai livre ? » : Roman le précise à part, pour ne pas mélanger." }
      ]
    },
    "chats#new" => {
      title: "Changer l'histoire",
      intro: "Choisis le genre de changement que tu veux faire avant de commencer.",
      items: [
        { what: "Choisir ce qui change", how: "Clique sur une carte : entrer dans la tête d'un personnage, changer un événement ou un caractère." },
        { what: "Être guidé ou non", how: "Coche « Me proposer des suggestions à chaque étape » pour recevoir des idées de suite." },
        { what: "Commencer", how: "Le bouton « Commencer » ouvre ton histoire : écris ensuite ton premier « et si… »." }
      ]
    },
    "chats#index" => {
      title: "Ton historique",
      intro: "Toutes tes conversations sur ce livre, de la plus récente à la plus ancienne.",
      items: [
        { what: "Reprendre une conversation", how: "Clique sur son titre : tu retrouves tout l'échange là où tu l'avais laissé." },
        { what: "Supprimer une conversation", how: "Le bouton « Supprimer » sur sa ligne. La suppression est définitive." },
        { what: "En commencer une nouvelle", how: "Le bouton « Nouvelle conversation »." }
      ]
    },
    "messages#sources" => {
      title: "Les sources d'une réponse",
      intro: "Les passages du livre sur lesquels Roman s'est appuyé pour répondre.",
      items: [
        { what: "Vérifier une réponse", how: "Lis les extraits : chacun indique le chapitre et la page." },
        { what: "Lire plus loin", how: "« Afficher la suite » déroule la fin d'un passage." },
        { what: "Revenir à la conversation", how: "Ferme ce panneau avec « Fermer »." }
      ]
    },

    # ---------- Explorer
    "graphs#show" => {
      title: "Explorer l'univers",
      intro: "La carte du livre : chaque point est un personnage, un lieu ou un objet, chaque trait un lien entre eux.",
      items: [
        { what: "Découvrir un personnage ou un lieu", how: "Sa fiche rassemble son portrait, ses liens et les passages du livre qui le racontent. Elle propose aussi « Parler avec… » et « Et si… ? », pour partir de ce personnage.",
          target: ".graph-node", pick: "main_character", side: "right", align: "center", try: "Clique sur « {name} », éclairé sur la carte." },
        { what: "Choisir ce que montre la carte", how: "Garde sur la carte seulement ce qui t'intéresse : les personnages, les lieux ou les objets.",
          target: ".graph-filter-drawer__toggle", side: "right", align: "start", try: "Clique sur « Filtres » pour ouvrir le panneau." },
        { what: "Voyager dans le récit", how: "La carte se redessine à l'étape de l'histoire que tu choisis.",
          target: ".book-strip", side: "bottom", align: "center", try: "Clique sur un chapitre du bandeau." },
        { what: "Retrouver tes découvertes", how: "« Mon parcours » montre d'un coup d'œil les personnages, les lieux et les liens déjà explorés.",
          target: ".graph__tool--trail", side: "left", align: "end", try: "Clique sur le bouton aux empreintes de pas." },
        { what: "Écouter l'Auteur", how: "Dans le panneau de discussion, l'écrivain commente son œuvre avec du recul : ses intentions, ses choix, l'ensemble du livre.",
          target: ".explorer-chat__perspective .persona-switch__option[title*='parle de son']", side: "left", align: "start",
          try: "Clique sur « Auteur »." },
        { what: "Écouter le Narrateur", how: "La voix qui raconte l'histoire : il en connaît tous les fils et te les déroule de l'intérieur.",
          target: ".explorer-chat__perspective .persona-switch__option[title*='voit toute']", side: "left", align: "start",
          try: "Clique sur « Narrateur »." },
        { what: "Parler à un personnage", how: "La liste « Personnage » réunit ceux du livre : celui que tu choisis te répond à la première personne, avec ce qu'il sait à ce moment du récit.",
          target: ".explorer-chat__perspective .persona-menu", open: ".explorer-chat__perspective .persona-switch__character [data-bs-toggle='dropdown']",
          side: "left", align: "start", done_on: ".dropdown-item", try: "Choisis qui te répond dans la liste." },
        { what: "Activer l'anti-spoiler", how: "Indique le dernier chapitre lu : le Narrateur et les personnages gardent le secret de la suite. L'Auteur, lui, parle de toute son œuvre.",
          target: ".explorer-chat__perspective .spoiler-menu", open: ".explorer-chat__perspective .spoiler-guard [data-bs-toggle='dropdown']",
          side: "left", align: "start", done_on: ".spoiler-menu__form button, .spoiler-menu__switch", try: "Choisis ton dernier chapitre lu, puis valide." },
        { what: "Imaginer une autre histoire", how: "L'onglet « Et si… ? » ouvre une histoire alternative : tu changes un événement ou une personnalité, et Roman écrit la suite. Mon aide s'adapte alors à ce mode.",
          target: ".explorer-chat__tab[data-explorer-tab='whatif']", side: "left", align: "start" }
      ]
    },
    # Explorer, onglet « Et si… ? » du chat : l'aide s'oriente vers l'histoire alternative (choisie à l'ouverture de la
    # bulle, selon l'onglet actif ; voir roman_page_variants)
    "graphs#show:what_if" => {
      title: "Et si… ? dans l'Explorer",
      intro: "Tu réécris le livre à côté de la carte : choisis ce qui change, et Roman écrit la suite avec les vrais personnages.",
      items: [
        { what: "Changer un événement", how: "L'issue d'un moment précis bascule, et tu découvres ses conséquences.",
          target: ".explorer-chat__perspective .persona-switch__option[title*='un moment précis']", side: "left", align: "start",
          optional: true, try: "Clique sur « Un événement »." },
        { what: "Changer une personnalité", how: "Un trait de caractère change, et tout le récit se réorganise autour.",
          target: ".explorer-chat__perspective .persona-switch__option[title*='trait de caractère']", side: "left", align: "start",
          optional: true, try: "Clique sur « Une personnalité »." },
        { what: "Partir d'un point de départ", how: "L'ampoule réunit des points de départ tirés du livre : chacun lance aussitôt une histoire réinventée.",
          target: ".explorer-chat__composer .chat-suggest__panel", open: ".explorer-chat__composer .chat-suggest__toggle",
          side: "left", align: "end", done_on: ".chat-suggest__question", try: "Clique sur le point de départ qui t'inspire." },
        { what: "Écrire librement", how: "Écris ce que tu veux : une question, une idée, un « et si… », la suite que tu imagines. Roman poursuit l'histoire à partir de tes mots ; l'ampoule propose aussi des suites, si tu cherches l'inspiration.",
          target: ".explorer-chat__composer", open: ".explorer-chat__composer .chat-suggest__toggle",
          opened: ".explorer-chat__composer .chat-suggest__panel", side: "left", align: "end", done_on: ".chat-suggest__question",
          try: "Écris ce que tu veux puis appuie sur Entrée, ou choisis une suite proposée." },
        { what: "Activer l'anti-spoiler", how: "Indique le dernier chapitre lu : l'histoire réinventée part de là, sans dévoiler la suite du livre.",
          target: ".explorer-chat__perspective .spoiler-menu", open: ".explorer-chat__perspective .spoiler-guard [data-bs-toggle='dropdown']",
          side: "left", align: "start", optional: true, done_on: ".spoiler-menu__form button, .spoiler-menu__switch",
          try: "Choisis ton dernier chapitre lu, puis valide." },
        { what: "Revenir à la discussion", how: "L'onglet « Discuter » te ramène aux questions fidèles au livre ; ton histoire réinventée t'attend dans « Historique ». Mon aide reprend alors le mode discussion.",
          target: ".explorer-chat__tab[data-explorer-tab='discuss']", side: "left", align: "start",
          try: "Clique sur « Discuter » quand tu veux revenir au livre." }
      ]
    },
    "entities#show" => {
      title: "Une fiche",
      intro: "Tout ce que le livre dit d'un personnage, d'un lieu ou d'un objet.",
      items: [
        { what: "Lire la fiche", how: "Son portrait, puis ses liens avec les autres." },
        { what: "Vérifier dans le texte", how: "Chaque information renvoie au passage du livre qui la justifie." },
        { what: "En parler", how: "Pose une question sur lui dans le chat, à côté de la carte." }
      ]
    },
    "facts#show" => {
      title: "Un lien entre deux éléments",
      intro: "Ce qui relie deux personnages, lieux ou objets, et où le livre le dit.",
      items: [
        { what: "Comprendre le lien", how: "La phrase en haut résume la relation." },
        { what: "Lire les citations", how: "Les extraits du livre qui prouvent ce lien." },
        { what: "Revenir à la carte", how: "Ferme ce panneau." }
      ]
    },
    "passages#show" => {
      title: "Un passage du livre",
      intro: "Un extrait du texte original, avec son chapitre et sa page.",
      items: [
        { what: "Lire l'extrait", how: "Le texte tel qu'il est écrit dans le livre." },
        { what: "Le situer", how: "Le chapitre et la page sont indiqués en haut." },
        { what: "Revenir en arrière", how: "Ferme ce panneau pour retrouver ta page." }
      ]
    },
    "summaries#show" => {
      title: "Un résumé",
      intro: "Le résumé d'un chapitre ou d'un épisode du livre.",
      items: [
        { what: "Lire le résumé", how: "L'essentiel du passage, en quelques lignes." },
        { what: "Aller plus loin", how: "Pose une question sur ce moment dans le chat." },
        { what: "Revenir en arrière", how: "Ferme ce panneau pour retrouver ta page." }
      ]
    },
    "stories#show" => {
      title: "Le récit",
      intro: "L'histoire du livre racontée en résumé, chapitre par chapitre.",
      items: [
        { what: "Lire le résumé", how: "Le synopsis du livre, ou le résumé des chapitres que tu as choisis." },
        { what: "Avancer à ton rythme", how: "Choisis les chapitres à afficher." },
        { what: "Éviter les spoilers", how: "Indique où tu en es : seuls les chapitres déjà lus sont résumés." }
      ]
    },
    "stories#choose_bookmark" => {
      title: "Où en es-tu ?",
      intro: "Ton marque-page : le dernier chapitre que tu as lu.",
      items: [
        { what: "Indiquer ta lecture", how: "Choisis le dernier chapitre que tu as lu." },
        { what: "Lire sans spoiler", how: "Roman ne dévoilera rien au-delà de ce chapitre, dans le chat comme dans le récit." },
        { what: "Avancer plus tard", how: "Déplace ton marque-page dès que tu as lu plus loin." }
      ]
    },
    "chapters#index" => {
      title: "Chapitres et résumés",
      intro: "Le livre découpé en chapitres, chacun avec son résumé.",
      items: [
        { what: "Lire le synopsis", how: "Le résumé de tout le roman, en haut de la page." },
        { what: "Parcourir les chapitres", how: "Chaque chapitre a son résumé : fais défiler la page." },
        { what: "Revenir au livre", how: "Le lien de retour, en haut." }
      ]
    },

    # ---------- Équipe (traitement des PDF)
    "pipelines#index" => {
      title: "Le traitement des livres",
      intro: "Pour l'équipe : l'état de traitement de chaque livre importé.",
      items: [
        { what: "Voir où en est un livre", how: "Chaque ligne indique l'étape atteinte." },
        { what: "Ouvrir un traitement", how: "Clique sur un livre pour voir le détail de ses étapes." },
        { what: "Repérer un blocage", how: "Un statut en erreur signale un traitement à reprendre." }
      ]
    },
    "monitoring#index" => {
      title: "Le suivi des comptes",
      intro: "Pour l'équipe : ce que font les lecteurs depuis la création de leur compte.",
      items: [
        { what: "Choisir une période", how: "7 jours, 30 jours ou Tout : les chiffres, l'entonnoir et le tableau suivent." },
        { what: "Voir ce que deviennent les inscrits", how: "L'entonnoir montre qui a ajouté un livre, posé une question, est revenu." },
        { what: "Comprendre un lecteur", how: "Clique sur son nom pour ouvrir sa fiche d'usage." }
      ]
    },
    "monitoring#show" => {
      title: "La fiche d'un lecteur",
      intro: "Pour l'équipe : l'usage d'un compte depuis sa création.",
      items: [
        { what: "Voir ses livres et ses conversations", how: "Bibliothèque et Conversations : ce qu'il a lu, avec Chat ou What If." },
        { what: "Relire ses questions", how: "La Chronologie reprend chaque action, jour par jour, avec le texte des questions." }
      ]
    },
    "corpus_versions#index" => {
      title: "Les versions du texte",
      intro: "Pour l'équipe : chaque version du texte d'un livre traitée par Roman.",
      items: [
        { what: "Comparer les versions", how: "La liste montre leur état et leur date." },
        { what: "Ouvrir une version", how: "Clique dessus pour voir ses étapes." },
        { what: "En lancer une nouvelle", how: "Le bouton de nouvelle version, pour retraiter le PDF." }
      ]
    },
    "corpus_versions#new" => {
      title: "Nouveau traitement",
      intro: "Pour l'équipe : préparer le traitement d'un PDF.",
      items: [
        { what: "Déposer le PDF", how: "Choisis le fichier à traiter." },
        { what: "Voir l'aperçu gratuit", how: "Roman analyse le découpage et estime le coût avant de dépenser quoi que ce soit." },
        { what: "Lancer", how: "Le traitement payant ne démarre qu'après ta confirmation." }
      ]
    },
    "corpus_versions#preview" => {
      title: "Aperçu avant traitement",
      intro: "Pour l'équipe : ce que Roman a compris du PDF, et ce que coûtera le traitement.",
      items: [
        { what: "Vérifier le découpage", how: "Les chapitres et les passages trouvés." },
        { what: "Lire le coût estimé", how: "Le montant des appels IA nécessaires." },
        { what: "Lancer ou annuler", how: "Rien n'est dépensé tant que tu n'as pas lancé." }
      ]
    },
    "corpus_versions#waiting" => {
      title: "Préparation",
      intro: "Pour l'équipe : le traitement se prépare.",
      items: [
        { what: "Patienter", how: "La page passe seule au suivi dès que tout est prêt." },
        { what: "Revenir plus tard", how: "Tu peux quitter la page : le travail continue." },
        { what: "Comprendre une page", how: "« Besoin d'aide ? », dans le menu, à tout moment." }
      ]
    },
    "corpus_versions#show" => {
      title: "Suivi du traitement",
      intro: "Pour l'équipe : chaque étape du traitement du livre, en direct.",
      items: [
        { what: "Suivre les étapes", how: "Nettoyage, structure, passages, résumés, graphe : chacune affiche son avancement." },
        { what: "Reprendre un traitement", how: "Le bouton de reprise relance une étape inachevée." },
        { what: "Contrôler le résultat", how: "Ouvre une étape pour voir ce qu'elle a produit." }
      ]
    },

    # ---------- Compte
    "devise/registrations#edit" => {
      title: "Mon compte",
      intro: "Tes informations de connexion.",
      items: [
        { what: "Changer ton e-mail ou ton mot de passe", how: "Modifie les champs, puis confirme avec ton mot de passe actuel." },
        { what: "Enregistrer", how: "Le bouton en bas du formulaire." },
        { what: "Revenir aux livres", how: "La Bibliothèque, dans le menu." }
      ]
    }
  }.freeze

  DEFAULT = {
    title: "Roman 2.0",
    intro: "Roman 2.0 te permet de discuter avec tes livres, d'explorer leurs personnages et de réécrire leur histoire.",
    items: [
      { what: "Retrouver tes livres", how: "La Bibliothèque, dans le menu : clique sur une couverture pour ouvrir un livre." },
      { what: "Vivre un livre", how: "Sur sa page : poser une question, explorer l'univers ou imaginer une autre trajectoire." },
      { what: "Comprendre une page", how: "« Besoin d'aide ? », dans le menu, où que tu sois : je t'explique ce que tu peux y faire." }
    ]
  }.freeze

  # Clé de la page affichée (une histoire alternative a sa propre aide)
  def roman_page_key
    key = "#{controller_path}##{action_name}"
    key == "chats#show" && @chat&.alternative? ? "#{key}:alternative" : key
  end

  # Aide de la page affichée ; une page sans texte dédié reçoit l'aide générale
  def roman_page_help
    PAGES.fetch(roman_page_key, DEFAULT)
  end

  # Variantes d'aide d'une même page, choisies par roman_guide_controller.js à l'ouverture de la bulle :
  #   default : l'aide de la page ; whatif : sur l'Explorer, quand l'onglet « Et si… ? » du chat est actif
  def roman_page_variants
    variants = { "default" => roman_page_help }
    variants["whatif"] = PAGES["graphs#show:what_if"] if roman_page_key == "graphs#show"
    variants
  end

  # « Montre-moi » (driver.js), en JSON pour roman_guide_controller.js : pour chaque variante, le nom de la page et
  # une étape par action
  def roman_page_tour_json
    roman_page_variants.transform_values do |help|
      { title: help[:title],
        steps: help[:items].map { |item| item.slice(:what, :how, :target, :pick, :open, :side, :align, :try, :done_on, :optional) } }
    end.to_json
  end
end
