# pg_dump 17 et plus écrit « SET transaction_timeout = 0; » en tête de db/structure.sql. PostgreSQL < 17 refuse ce
# paramètre : le schéma ne se charge plus (db:test:prepare, db:schema:load), et toute la suite de tests échoue.
# La ligne est retirée après chaque dump, quelle que soit la version de pg_dump du poste.
Rake::Task["db:schema:dump"].enhance do
  path = Rails.root.join("db/structure.sql")
  next unless File.exist?(path)

  content = File.read(path)
  File.write(path, content) if content.sub!(/^SET transaction_timeout = 0;\n/, "")
end
