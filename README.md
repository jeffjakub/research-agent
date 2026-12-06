# research-agent

A small market research agent. You give it a goal, like *"Find what changed in my market this week that matters to me."* It decides which sources to read, in what order, what is worth reporting, and when it is done. Then it hands you a short brief, or tells you nothing was worth your time.

It only reads and reports. It cannot post, email, buy, or change anything.

## Is it really an agent?

| # | Test | How this repo meets it |
|---|------|------------------------|
| 1 | **Goal, not a script** | The run starts from a goal in `config.yaml` (or `--goal`). There is no list of steps anywhere in the code. |
| 2 | **Tools** | The model calls 8 tools: `list_sources`, `fetch_source`, `fetch_url`, `read_item`, `recall_findings`, `save_finding`, `finish`, `finish_nothing` (`tools.py`). |
| 3 | **It chooses** | Each turn the model picks the next tool. The loop in `agent.py` just runs what it picked. Two runs with the same config can take different paths; each run's log in `runs/` shows the one it took. |
| 4 | **It reacts** | Every tool result goes back into the conversation before the model's next turn. |
| 5 | **It stops itself** | The run ends when the model calls `finish` or `finish_nothing`. Code only enforces a max step count and a max estimated cost. |
| 6 | **It can say "nothing"** | `finish_nothing(reason)` is a normal ending, and the prompt tells it that is a good result when true. |
| 6b | **It handles failure** | A failed tool (403, timeout, missing Reddit credentials, bad arguments, unknown tool) comes back to the model as an error result, never a crash. Repeating an identical failed call is refused. The brief's list of failed sources is written by code from the run log. |
| 7 | **No made-up numbers** | After the run, code pulls every number out of the brief and checks it appears in some tool result. Any that don't are flagged as UNVERIFIED in the output. `save_finding` also rejects URLs that were not fetched and quotes that are not word for word. |
| 8 | **Human approves changes** | No tool writes anywhere except a local SQLite file. You read the brief and decide. |

## Install

```bash
pipx install git+https://github.com/redavio/research-agent
```

Or from a local copy (this fork requires Python >= 3.11; verified on 3.14):

```bash
uv venv --python 3.14 .venv
uv pip install --python .venv/bin/python -e ".[dev,youtube]"
```

`uv` is used because the macOS system `python3` is 3.9. Run the test suite with
`.venv/bin/python -m pytest` (36 tests, no network or keys needed).

## Configure

```bash
cp config.example.yaml config.yaml
```

Edit `config.yaml`: what you sell and to whom, competitors (name and URLs), sources, what you care about, what to ignore, and the caps. Source types: `rss`, `web`, `youtube`, `reddit`. The example is a made-up B2B SaaS marketing analytics company.

### Inference: Nous Portal (no vendor API key)

This fork runs against the **Nous Portal subscription proxy**, so no OpenAI or
Anthropic key is needed. Log in once with `hermes portal`, then start the proxy:

```bash
hermes proxy start --provider nous   # listens on http://127.0.0.1:8645/v1
```

`scripts/run-research.sh` starts the proxy on demand if it is not already
listening, and sets `OPENAI_BASE_URL` / `OPENAI_API_KEY` (the proxy ignores the
key and attaches/refreshes your Portal credential). Use that wrapper to run:

```bash
./scripts/run-research.sh --goal "Tell me only if a competitor changed its pricing page."
```

The default model is `openai/gpt-5.4-mini`, a newer mini-tier model served
through Portal. Comparable Portal models, all verified to support the tool
calling this agent depends on: `openai/gpt-4.1-mini` (upstream's default),
`anthropic/claude-haiku-4.5`, `tencent/hy4-flash`, `z-ai/glm-5.3-flash`. Set one
in `llm.model` or via `RESEARCH_LLM_MODEL`.

**Cost note:** Portal calls draw on subscription quota, not a per-token API
bill. `llm.price_per_mtok` in the config is a *nominal* value that keeps
`limits.max_cost_usd` functioning as a runaway-loop guard; the dollar figure in
the brief is an internal estimate, not spend. `limits.max_steps` is the real loop
bound. If the subscription expires, the proxy stops serving until renewed.

Optional, for reddit sources (free "script" app at reddit.com/prefs/apps):

```
REDDIT_CLIENT_ID=...
REDDIT_CLIENT_SECRET=...
```

<details><summary>Using vendor keys instead (upstream behaviour)</summary>

Set `llm.model` to an unprefixed id such as `gpt-4.1-mini` and export the key:

```
OPENAI_API_KEY=...
# or ANTHROPIC_API_KEY=... with RESEARCH_LLM_PROVIDER=anthropic
```

Do not set `OPENAI_BASE_URL` in that case.
</details>

## Run

```bash
research-agent run --config config.yaml
research-agent run --config config.yaml --goal "Tell me only if a competitor changed its pricing page."
```

It prints each tool the model chose as it goes, then the brief. Each run saves two files in `runs/`:

- `<run>-brief.md`: the brief, the number check, and the list of sources that failed.
- `<run>-log.json`: every step, every tool call the model chose, token counts and cost.
- `<run>-results.json`: the run in the shape the dashboard reads (brief, findings, steps, number check, failed sources, cost).

Memory lives in `research_memory.sqlite`. A story reported before is not saved twice: its sighting count goes up instead, so things that keep coming back stand out. Competitor pages are hashed, so the agent can tell "changed" from "unchanged" from "first time seen".

## Dashboard

A small React app that shows one run: the brief, the findings, and every step the agent chose. It only displays a run; the CLI does the running.

```bash
cd dashboard && npm install && cp ../runs/<run>-results.json public/results.json && npm run dev
```

It ships with a sample run in `public/results.json`. Open any other run with the "Open results file" button, or load one by address with `?src=<file>`. To share it with your team, deploy the `dashboard` folder to Vercel (or any static host) with your `results.json` in `public/`.

## Make it yours

Research Agent is a starting point, not a finished product. Fork it and change anything:

- **Brand the dashboard.** It ships unbranded. Set your name and logo in
  `dashboard/src/brand.ts` and your brand color (one CSS variable, `--brand`) at the
  top of `dashboard/src/index.css`. It's styled with Tailwind and follows the
  system's light or dark mode.
- **Reuse the screens in your own app.** The screens live in
  `dashboard/src/components/` and take the result (typed in `dashboard/src/types.ts`)
  as props; they load nothing themselves. `dashboard/src/App.tsx` is the only part
  that reads `results.json`, so copy the components and types into any React +
  Tailwind app and feed them from your own API. Add a `brand` color to your
  Tailwind config.
- **Change the screens or build your own app.** Everything on screen comes from one file, `results.json`. Build your own React app, internal tool or AI agent on it.
- **Change what it watches.** Your business, competitors, sources, what to care about and what to ignore are in `config.yaml`; the caps are there too.
- **Change how it works.** The prompt and loop are in `agent.py`, the tools in `tools.py`. Add a source type next to the others in `sources.py`.

## Where your data goes

- Your config and what the agent reads go to the inference provider you choose. In this fork that is **Nous Portal** via the local subscription proxy (`http://127.0.0.1:8645`); nothing leaves your machine except to the sources it reads and the Portal inference endpoint.
- It reads the public sources you list and any public page it decides to open, and calls Reddit and YouTube if you list those sources.
- Run logs, briefs and memory stay on your machine. Nothing is sent to Redavio.

## Cost

With `gpt-4.1-mini` and the example config, a full run took 15 to 21 steps and cost about $0.04 to $0.07. A narrow goal that ended in "nothing to report" took 4 steps and cost under $0.01. With Anthropic's `claude-haiku-4-5` a full run costs more, about $0.10 to $0.20. The hard cap defaults to $0.40 a run (`limits.max_cost_usd`). Costs are estimates from token counts and the price table in `llm.py`. In this fork `llm.price_per_mtok` is a nominal value for the Portal model: calls draw on subscription quota, so these dollar figures are internal estimates, not a bill. `limits.max_steps` is the real loop bound.

## Tests

```bash
.venv/bin/pip install -e ".[dev]"
.venv/bin/pytest
```

Tests use a scripted fake model and fake sources, so they need no network or keys. They cover model-chosen order, reacting to results, stopping, the nothing path, failures, both caps, the number check, config loading, and memory dedup.

## Limits

- The brief is only as good as the model. `gpt-4.1-mini` sometimes reports things that are only loosely relevant. A stronger model gives sharper judgement for more money.
- The number check proves a number appeared somewhere in what the agent read, not that it is used correctly in context.
- Some sites block bots (the example's third competitor does, on purpose, to show the failure path). Pages that need JavaScript return little text.
- Reddit needs free API credentials. Without them the source returns a clear error and the run carries on.
- YouTube transcripts are best effort; without them the agent sees the video description.
- Pages it reads can contain text written to steer an AI. It can only read and save notes, so the worst case is a misleading brief. Check the sources it cites.
- No web search tool. The agent reads your sources and follows links it finds.

## License

MIT. See `LICENSE`.
