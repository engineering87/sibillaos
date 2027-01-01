<div align="center">

<img src="branding/banner.png" alt="SibillaOS" width="820"/>

<br/>

**Install Linux, get a working LLM API. Nothing leaves the machine.**

[![License](https://img.shields.io/badge/license-Apache--2.0-2e9e63.svg)](LICENSE)
[![Base](https://img.shields.io/badge/base-Ubuntu%2026.04%20LTS-e95420.svg)](https://ubuntu.com)
[![Build](https://github.com/engineering87/sibillaos/actions/workflows/build-iso.yml/badge.svg?branch=main)](https://github.com/engineering87/sibillaos/actions/workflows/build-iso.yml)
[![Release](https://img.shields.io/github/v/release/engineering87/sibillaos?color=3ddc84&label=release)](https://github.com/engineering87/sibillaos/releases)
[![Docs](https://img.shields.io/badge/docs-sibillaos-3ddc84.svg)](https://engineering87.github.io/sibillaos/)

[Documentation](https://engineering87.github.io/sibillaos/) - [Releases](https://github.com/engineering87/sibillaos/releases) - [Roadmap](ROADMAP.md) - [Why not just Ollama?](#why-not-just-ollama)

</div>

<br/>

<p align="center">
<img src="branding/demo-quickstart.svg" alt="Example SibillaOS session: sibilla status, then a chat completion through the gateway" width="760"/>
<br/>
<sub>Recorded by CI from a real session, on every push.</sub>
</p>

<br/>

Running a local LLM still means picking an engine, matching a model to your VRAM, choosing a quantization and wiring up a service. SibillaOS does all of that for you. Boot the ISO, walk through the standard Ubuntu screens (locale, network, disk, your user), and the first thing your machine does after installing is serve an OpenAI-compatible API.

```console
$ curl http://myserver:8080/v1/chat/completions \
    -H "Authorization: Bearer $(sudo cat /etc/llmd/apikey)" \
    -d "{\"model\": \"$(sudo cat /etc/llmd/model)\", \"messages\": [{\"role\": \"user\", \"content\": \"hello\"}]}"
```

<br/>

## Quick start

Already on Ubuntu 26.04? You do not have to reinstall anything. Add the repository and turn the box into an LLM appliance:

```console
$ curl -fsSL https://engineering87.github.io/sibillaos/apt/sibillaos-archive-key.asc \
    | sudo gpg --dearmor -o /usr/share/keyrings/sibillaos-archive-keyring.gpg
$ printf 'Types: deb\nURIs: https://engineering87.github.io/sibillaos/apt/\nSuites: ./\nSigned-By: /usr/share/keyrings/sibillaos-archive-keyring.gpg\n' \
    | sudo tee /etc/apt/sources.list.d/sibillaos.sources
$ sudo apt update && sudo apt install llmd
$ sudo sibilla setup
```

`sibilla setup` detects the hardware, installs the engine if it is missing, pulls a fitting model and serves the API on port 8080. It is a good guest: it does not touch your firewall or your other package sources, and trying it is reversible: `sudo sibilla remove` takes out everything it installed, restores what it displaced and leaves the machine as it found it (CI verifies exactly that on every push).

For a whole machine or a VM from scratch, build one of the images and install it. Two paths, both end at the same place.

> Prebuilt images are currently not attached to releases. SibillaOS images are modified Ubuntu, and [Canonical's IP policy](https://canonical.com/legal/intellectual-property-policy) requires its approval to redistribute modified versions bearing its trademarks; until Canonical grants that permission, no prebuilt image is distributed. CI still builds and tests both images on every push, and building your own takes one command (see [Building from source](#building-from-source)). If permission is granted, prebuilt images return to Releases.

**Cloud image (fastest, no USB).** Build the qcow2 for your architecture (`bash cloud/build-cloud.sh`), and boot it in your hypervisor with a cloud-init user-data that sets your user and SSH key, exactly as you would any Ubuntu cloud image.

**ISO (bare metal or VM).** Build it (`bash iso/build.sh`), write it to a USB drive, boot it and pick "Install SibillaOS (automated)":

```console
$ sudo dd if=sibillaos.iso of=/dev/sdX bs=4M status=progress
```

Either way, first boot detects the hardware, picks the engine and a fitting model, downloads it and brings up the API. Then, on the machine:

```console
$ sibilla status
engine:  ollama (active)
model:   hf.co/bartowski/Qwen_Qwen3-4B-GGUF
api:     http://192.168.1.50:8080 (key in /etc/llmd/apikey)

$ KEY=$(sudo cat /etc/llmd/apikey)
$ MODEL=$(sudo cat /etc/llmd/model)
$ curl http://localhost:8080/v1/chat/completions \
    -H "Authorization: Bearer $KEY" \
    -H "Content-Type: application/json" \
    -d "{\"model\": \"$MODEL\", \"messages\": [{\"role\": \"user\", \"content\": \"hello\"}]}"
```

From another machine, swap `localhost` for the address `sibilla status` prints and copy the key from `/etc/llmd/apikey`.

Where to go next:

- switch model: `sudo sibilla model use ID` (`sibilla model list` shows what fits your machine)
- HTTPS: `sudo sibilla tls enable myserver.lan` (add `--acme you@example.org` for a public hostname)
- editor and agent config: `sudo sibilla connect` (`--write` places Continue and aider configs; `--env`, `--mcp`, `--snippet python|node` emit ready-made formats; `--remote` generates the script that configures your workstation, key prompted there)
- agents via MCP: `sudo sibilla mcp enable` serves the model as Model Context Protocol tools
- chat interface: `sudo sibilla webui enable` (Open WebUI on port 3000)
- something wrong: `sudo sibilla doctor` produces a paste-ready report for your issue, secrets excluded
- how fast is my machine: `sudo sibilla bench` measures first-token latency and tokens/s, in a table worth sharing

## How it works

<p align="center"><img src="branding/overview.svg" alt="SibillaOS in one picture: your tools reach one authenticated door; behind it, your machine serves a local LLM that fits its hardware, with chat, voice, vision, RAG, guard and org login one command away, on Ubuntu 26.04 LTS. Nothing leaves the machine." width="820"/></p>

The installer detects your hardware and makes the decisions a human would otherwise have to research.

| | |
|---|---|
| **Engine selection** | vLLM in an OCI container on datacenter GPUs (24 GB VRAM and up), Ollama everywhere else, CPU-only machines included. Since 0.12 a pinned llama.cpp server is the opt-in third engine, serving the sharded and multimodal GGUFs the other paths cannot. |
| **Model sizing** | [llmfit](https://github.com/AlexsJones/llmfit) recommends only models that actually fit your VRAM and RAM, with the best quantization and a speed estimate. |
| **Curated catalog** | Permissively licensed (Apache-2.0/MIT), non-gated Hugging Face repos; the large tier alone adds the ollama.com registry, with the same sha256 digest verification. Verified ids, signed list. |
| **Resilient download** | The model is pulled from Hugging Face during install and resumed at first boot if the connection drops. |
| **Single endpoint** | One OpenAI-compatible API on port 8080 with mandatory bearer tokens: multiple keys with per-key revocation (`sibilla key`), structured access logs. Engines stay on loopback. `sibilla tls enable HOSTNAME` switches the gateway to HTTPS (local CA, or Let's Encrypt with `--acme`). |
| **One CLI** | `sibilla status` is a health view of the whole stack: engine, served models, disk usage of the model store, GPU utilization, gateway reachability. |
| **Model management** | `sibilla model list` shows what fits your machine, `sibilla model use ID` downloads and switches the served model, `import FILE` brings one in from a USB stick or shared drive (accepted only if it matches the signed catalog digests), `rm` and `prune` reclaim disk. |
| **Observability** | `sibilla metrics enable` serves Prometheus metrics behind the same API key; Grafana dashboard included in [docs/observability](docs/observability/). |
| **Chat interface** | `sibilla webui enable` starts Open WebUI on port 3000 as an opt-in container, wired to the local engine; `sibilla oidc enable` puts it behind your organization's OIDC provider (Entra, Keycloak, Google), secret on stdin, API keys untouched. See [docs/oidc.md](docs/oidc.md). |
| **Editor hookup** | `sibilla connect` prints ready-to-paste configuration for VS Code (Continue, Cline), aider and any OpenAI-compatible client. |
| **Agent hookup** | `sibilla mcp enable` exposes the local model to MCP clients (Claude Code and other agent frameworks) as `chat` and `list_models` tools, behind the same API keys. See [docs/mcp.md](docs/mcp.md). |
| **Config as code** | Declare the desired state (model, TLS, metrics, MCP, WebUI, speech, rerank, guard) in one profile file; `sibilla apply` converges the machine onto it, idempotently. `apply export` turns a configured machine into a profile; cloud-init drops the file and first boot picks it up. See [docs/configuration.md](docs/configuration.md). |
| **Fleet** | `sibilla fleet apply\|check\|status` pushes the profile and aggregates drift and health across every machine in a plain hosts file, over your own SSH - no agent, no credential store, and profiles carry no secrets by design. See [docs/fleet.md](docs/fleet.md). |
| **Air-gapped** | Machines with no outbound network install from a companion payload volume: models travel by USB stick, verified against the signed catalog digests on both ends. CI proves it on every push in a network-restricted VM. See [docs/airgap.md](docs/airgap.md). |
| **Local RAG** | `/v1/embeddings` through the same gateway and keys: pull a catalog embedding model (`sibilla model pull`) and point any OpenAI-compatible RAG framework at this machine. See [docs/embeddings.md](docs/embeddings.md). |
| **Speech-to-text** | `sibilla speech enable` serves `/v1/audio/transcriptions` (OpenAI shape, srt/vtt included) behind the same keys: whisper.cpp repackaged from its pinned release, model digest-verified from the signed catalog, audio never leaves the machine. See [docs/speech.md](docs/speech.md). |
| **Reranking** | `sibilla rerank enable` serves `/v1/rerank` behind the same keys: the missing middle of RAG (retrieve wide with embeddings, rerank, hand the model the best few), Qwen3-Reranker-0.6B digest-verified from the signed catalog on a pinned loopback llama.cpp server. See [docs/rerank.md](docs/rerank.md). |
| **Guard** | `sibilla guard enable` screens chat requests with a loopback verdict model (Qwen3Guard, digest-verified): Unsafe requests get an explicit refusal, everything else reaches the engine untouched, and the guard fails closed. See [docs/guard.md](docs/guard.md). |
| **Large models** | A dedicated catalog tier for models bigger than your GPU (layers spill to RAM), strictly opt-in: first boot never picks one. `sibilla model list` shows what your machine can hold, `use` refuses anything past the RAM floor before downloading a single byte and states the speed cost when it fits, `status` shows the real GPU/CPU placement and `bench` tells the truth about the speed. See [docs/large-models.md](docs/large-models.md). |

The base install is a headless server; a desktop variant is on the roadmap.

## Why not just Ollama?

Fair question: `curl ollama.com/install.sh | sh` is one line, and SibillaOS ships that very engine. The difference is everything around it, and it matters the moment the machine serves anyone but you:

| Plain engine install | SibillaOS |
|---|---|
| API open to whoever reaches the port | Mandatory bearer keys from the first second, per-client keys with instant revocation, TLS in one command |
| You trust whatever the download gave you | Models verified against a GPG-signed catalog with per-file sha256 digests; a mismatched artifact is refused |
| Configuration lives in your shell history | One declared profile file; `sibilla apply` converges any machine onto it, cloud-init included |
| Needs the internet to exist | Installs and serves fully air-gapped from a verified USB payload |
| Uninstall is a guess | `sibilla remove` takes out exactly what was installed and restores what it displaced, CI-verified |
| You wire up agents, RAG and editors by hand | MCP tools, `/v1/embeddings` and editor configs served by the same box, behind the same keys |

None of this is a criticism of Ollama, which does its job excellently - it is the job of turning an engine into an appliance someone can audit, replicate and walk away from. If you serve only yourself on localhost, plain Ollama is probably all you need. The moment there is a network, a team, a compliance question or a second machine, the difference is the product.

## Architecture at a glance

<p align="center"><img src="branding/architecture.svg" alt="SibillaOS architecture in detail: clients reach one authenticated gateway on port 8080; the engines, whisper, rerank, the guard, MCP, oauth2-proxy and the WebUI stay on loopback; llmd-hw and llmfit pick the engine and model; Ubuntu 26.04 LTS underneath" width="760"/></p>

The engines never listen off-host: the gateway is the only door in. The full decision log is in [docs/architecture.md](docs/architecture.md).

## Building from source

Building your own image is the current path (see the trademark note in the Quick start); you only need `xorriso` and `curl` (no root). The build downloads the official Ubuntu 26.04 live-server ISO, verifies its checksum and repacks it with the SibillaOS autoinstall, packages and branding:

```bash
sudo apt-get install xorriso
./packages/build-debs.sh       # build the llmd-* debs
./iso/build.sh                 # out/sibillaos-<version>-amd64.iso
```

Every push to `main` also builds the ISO in CI, boots it in QEMU and runs the automated install end to end; the image is attached to each run as an artifact.

Installed systems receive llmd package updates through the project's signed [APT repository](apt/README.md), preconfigured on every image: a plain `sudo apt update && sudo apt upgrade` keeps the stack current between reinstalls.

## Repository layout

```
iso/          ISO repack (official Ubuntu live-server + payload) and autoinstall
cloud/        qcow2 cloud image bake (official Ubuntu cloud image + payload)
packages/     Debian packages: hardware detection, engines, gateway, first boot
catalog/      curated model list (signed JSON)
branding/     logo, banner and wallpaper
docs/         documentation (published at engineering87.github.io/sibillaos)
```

## Status

Proven on every push, not promised: CI builds the ISO, boots it under BIOS and UEFI with Secure Boot, runs the install end to end, gets a real chat completion through the gateway on first boot, and upgrades the previous published release in place. Ten releases shipped this way. Engine versions are pinned in the installer. Release ISOs walk you through the standard installer screens and you choose your own credentials; only the fully unattended CI images use a fixed test user. The design and decision log live in [docs/architecture.md](docs/architecture.md); where the project is going is in [ROADMAP.md](ROADMAP.md).

## Call for GPU testers

CI proves everything except silicon: if you own an NVIDIA card, an AMD
card or a Ryzen APU, thirty minutes and [docs/validation/gpu.md](docs/validation/gpu.md)
turn your machine into exactly the data this project needs. `sibilla
bench` and `sibilla doctor` produce paste-ready, secret-free results.

## Contributing

Contributions are welcome. [CONTRIBUTING.md](CONTRIBUTING.md) covers the build setup, the CI test suite your change has to pass, and the criteria for model catalog additions.

## Built on

SibillaOS is an integration: the value it adds lives around excellent upstream projects, each pinned to an exact release and verified against recorded or published checksums.

| Project | What it does here | License |
|---|---|---|
| [Ollama](https://github.com/ollama/ollama) | The default inference engine | MIT |
| [vLLM](https://github.com/vllm-project/vllm) | The datacenter-GPU inference engine | Apache-2.0 |
| [llmfit](https://github.com/AlexsJones/llmfit) by Alex Jones | Hardware-aware model recommendation: which models actually fit this machine, at which quantization ([llmfit.org](https://www.llmfit.org/)) | MIT |
| [whisper.cpp](https://github.com/ggml-org/whisper.cpp) by Georgi Gerganov and the ggml authors | Local speech-to-text behind the gateway | MIT |
| [llama.cpp](https://github.com/ggml-org/llama.cpp) by Georgi Gerganov and the ggml authors | The third engine, plus reranking and the guard verdict model | MIT |
| [oauth2-proxy](https://github.com/oauth2-proxy/oauth2-proxy) | OIDC login for the WebUI | MIT |
| [Caddy](https://github.com/caddyserver/caddy) | The authenticated gateway | Apache-2.0 |
| [Open WebUI](https://github.com/open-webui/open-webui) | The opt-in chat interface | Open WebUI License (BSD-3-Clause + branding clause) |

## License

Apache-2.0, see [LICENSE](LICENSE). Bundled components keep their own licenses, listed above. NVIDIA drivers are not redistributed by this repository; the ISO installs them from the Ubuntu `restricted` component. Models are downloaded by the user from Hugging Face or, for the large tier, the ollama.com registry, under their respective licenses.

SibillaOS is an independent operating system based on Ubuntu. It is not affiliated with, endorsed by, or sponsored by Canonical Ltd. Ubuntu is a registered trademark of Canonical Ltd.; Linux is the registered trademark of Linus Torvalds in the U.S. and other countries; all other trademarks are the property of their respective owners.

SibillaOS is built almost entirely from free and open-source software. The source code for the unmodified Ubuntu packages redistributed in the images is available from the official Ubuntu archives (archive.ubuntu.com, packages.ubuntu.com); the source for SibillaOS's own packages and build tooling is this repository. If you cannot locate the source for any component we ship, open an issue and we will provide it.
