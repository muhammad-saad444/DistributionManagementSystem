# The server behind Ask depotOS

A Cloudflare Worker. The app sends a question and the person's sign-in; the server checks they may
ask, counts the question, and has Claude Haiku pick the report. The app works out the figures.

- The Anthropic key is a Cloudflare **Secret** named `ANTHROPIC_API_KEY`. Never put it in a file here.
- Daily limits: `PER_USER` and `PER_DAY` in `wrangler.jsonc`.
- Tests: `npm test` (needs Java 21 and the Firebase CLI).
- The app uses it once its address is in `askServer`, `lib/features/ask_ai/data/ask_claude.dart`.
- Online: Cloudflare builds it from the `new_work` branch, root directory `server/ask`, at every push.
