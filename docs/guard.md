# The guard: a verdict before the engine

An appliance that serves third parties through API keys eventually
faces the question every serving stack faces: what happens when a
request asks for something the operator does not want answered?
`sibilla guard enable` puts a guard model in front of chat:

```console
$ sudo sibilla guard enable
```

downloads Qwen3Guard-Gen-0.6B (Apache-2.0, ~805 MB, digest-verified
against the signed catalog, fail closed) and routes
`/v1/chat/completions` through a loopback guard stage. For every
request, the text of every message - system, user, assistant, tool -
is classified by the verdict model; requests judged Unsafe are
refused with an explicit, machine-readable error:

```json
{"error": {"message": "blocked by the guard model (safety: Unsafe; categories: Violent.)",
           "type": "sibilla_guard", "code": "content_blocked"}}
```

Everything else reaches the engine untouched - same body, streaming
included - and every other exposed endpoint (embeddings, rerank,
audio) keeps its straight path. The guard cannot be sidestepped by
asking another door: chat is the only generation endpoint the
gateway exposes at all, so there is no unscreened `/v1/completions`
or native `/api/generate` to fall back to (see the allowlist note
below). Requests judged Controversial are forwarded and
logged; set `LLMD_GUARD_STRICT=1` on `llmd-guard-proxy.service` to
block them too.

## What runs underneath

Two loopback services behind the gateway's 401, in the standard
sandbox: the verdict model on a second llama-server (the same pinned
binary the reranker ships - one llama.cpp serves both sidecars), and
a dependency-free Python stdlib proxy that asks it for the verdict
and forwards or refuses. The official Qwen3Guard safety template
travels inside the GGUF itself, so the verdict prompt is the vendor's
own, not ours.

## The gateway is an allowlist

A security review of v0.12 found that the gateway proxied every
authenticated path straight to the engine: `/v1/completions`,
`/v1/responses` and the engine's native `/api/chat` and
`/api/generate` reached the model unscreened while the guard watched
only `/v1/chat/completions`, and any API key could call `/api/pull`
and `/api/delete` - download or remove models. Since then the gateway
exposes exactly the surface the appliance promises -
`/v1/chat/completions`, `/v1/models`, `/v1/embeddings`, plus the
routes you enable (audio, rerank, MCP, metrics) - and answers 403
with a machine-readable `endpoint_not_allowed` error on everything
else. The engine's native API stays loopback-only: an API key
authenticates a client of the appliance, it does not make anyone a
model admin. Model management belongs to `sibilla model` on the
machine. CI asserts both halves: the rendered config contains no
catch-all engine route, and a live install refuses `/api/pull`,
`/api/delete`, `/api/tags` and `/v1/completions` with a valid key.

## The honest edges

The guard fails closed, in every sense a second review round taught
us: if the verdict model does not answer, the request does not pass
(the error says so, and how to disable); a request with no
classifiable text is refused with 400 `nothing_to_classify`, not
waved through; JSON bodies with duplicate or case-colliding keys
(`messages` next to `Messages`, Unicode folding included - a long-s
`me&#383;&#383;ages` is `messages` to Go) are refused with 400, because Go's
JSON decoder matches field names case-insensitively while Python's
does not, and the engine must never read a message the guard did not
see; the engine receives the re-serialized body the guard screened,
never the raw bytes; and the verdict is default-deny: only a
recognized `Safe` (or `Controversial` outside strict mode) forwards,
any other or malformed answer blocks. The verdict covers the text of
every message, whatever its role; a content part of a type the guard
does not recognize (vLLM also reads `input_text`, `output_text`,
`thinking` and bare strings as text) is refused rather than skipped;
images in vision requests are not classified, and neither is text
inside `tools`, `tool_calls` or the assistant `reasoning_content` field - tool definitions and reasoning do not pass the
verdict.

The guard covers the gateway and the MCP chat tool: with the guard
on, `/v1/chat/completions` and the MCP `chat` tool both route through
the guard proxy (the review found MCP was a second, unscreened door to
the engine; it no longer is, and CI probes it). Open WebUI talks
to the engine directly on loopback, so chats through the WebUI do NOT
pass the guard: it screens the API surface you hand keys out for, not
the local operator's own browser. A 0.6B classifier is a filter, not a
guarantee: pair it with `sibilla doctor --redteam` to see how your
configuration actually behaves under adversarial prompts. And as
always, every verdict happens on loopback: nothing leaves the
machine, including the prompts someone tried.

Disable any time with `sudo sibilla guard disable`; the chat route
returns to the engine directly.
