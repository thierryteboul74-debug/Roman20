# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Overview

Roman20 is a Rails 8.1 app (generated from the Le Wagon rails-templates) where users keep a library of books and chat with an LLM assistant about each book. The UI text, flash messages and LLM system prompt are in **French**, so keep new user-facing strings in French.

Stack: PostgreSQL, Devise (auth), Pundit (gem installed but not yet wired into `ApplicationController`), Bootstrap 5 + simple_form + Sprockets/SassC for CSS, importmap + Turbo + Stimulus for JS (no Node build step), `ruby_llm` for LLM calls (OpenAI, key in `OPENAI_API_KEY` via `.env`/dotenv), `neighbor` gem (for pgvector embeddings, not used yet).

## Commands

- `bin/setup` — install gems, prepare DB, start server (`--skip-server` to skip starting)
- `bin/dev` — run the Rails server (just `rails server`; no Procfile/asset watcher)
- `bin/rails db:migrate` / `bin/rails db:seed`
- `bin/rails test` — all tests; single file: `bin/rails test test/models/chat_test.rb`; single test: `bin/rails test test/models/chat_test.rb:12`
- `bin/rubocop` — lint (rubocop-rails-omakase)
- `bin/brakeman`, `bin/bundler-audit`, `bin/importmap audit` — security checks
- `bin/ci` — runs the full pipeline defined in `config/ci.rb` (setup, rubocop, audits, brakeman, tests, seed replant)

## Architecture

**Domain model** (see `db/schema.rb`): `Author` → `Book`; `Book` ↔ `Genre` via `BookGenre`; `User` ↔ `Book` via `UsersBook` (a user's library). A `Chat` belongs to both a `User` and a `Book`; it has many `Message`s (`role` is `"user"` or `"assistant"`) and many `Artefact`s.

**Scoping/authorization**: `ApplicationController` requires login for every action (`authenticate_user!`). Records are scoped through `current_user` (`current_user.books.find`, `current_user.chats.find`) rather than Pundit policies — follow that pattern.

**Routes**: chats are nested under books for `index/show/create` (`book_chat_path(book, chat)`), but `destroy`, `messages#create` and `artefacts#create` hang off a top-level `chats` resource (`chat_messages_path(chat)`). `config/routes.rb` declares resources (books, artefacts, authors, genres, users_books) whose controllers don't exist yet.

**Chat / LLM streaming flow** (spans several files):
1. `MessagesController#create` saves the user message, creates an **empty assistant `Message`** placeholder, and enqueues `ChatResponseJob` with its id; responds with `app/views/messages/create.turbo_stream.erb` (appends both messages).
2. `ChatResponseJob` rebuilds the conversation (last `HISTORY_LIMIT` non-empty messages) into a `RubyLLM.chat`, streams the answer, and periodically broadcasts `Turbo::StreamsChannel.broadcast_replace_to(chat, …)` replacing the assistant message's `dom_id` with the `messages/_message` partial. On error, the message content is replaced with an error string. Model and system prompt are constants in the job.
3. `chats/show.html.erb` subscribes with `turbo_stream_from @chat`. Stimulus controllers `chat_scroll` (auto-scroll `#messages`) and `submit_on_enter` handle UX.

The `Message` validation only requires `content` for user messages, so the empty assistant placeholder is valid — keep that in mind when changing validations.

Jobs/Cable: development uses the default in-process async adapters (Action Cable `async`), so broadcasts only reach the browser from the server process, not from a separate `rails console`. Production uses Solid Queue / Solid Cable / Solid Cache (separate `queue`/`cable`/`cache` databases) and deploys with Kamal (`config/deploy.yml`, `.kamal/`).
