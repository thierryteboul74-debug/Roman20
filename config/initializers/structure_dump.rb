# Génération de db/structure.sql : sans les COMMENT de pg_dump.
#
# Sur Heroku Postgres, les extensions (vector, unaccent) appartiennent à un rôle de la plateforme, pas
# à l'utilisateur de l'application. Un « COMMENT ON EXTENSION … » dans structure.sql échoue donc
# (« must be owner of extension unaccent ») lorsque Rails charge le fichier sur une base vide,
# ce que fait `db:migrate` au premier déploiement (release phase).
# Le schéma Roman 2.0 n'utilise aucun autre COMMENT : --no-comments ne retire que ces deux lignes.
ActiveRecord::Tasks::DatabaseTasks.structure_dump_flags = ["--no-comments"]
