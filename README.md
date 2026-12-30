# Claude sandbox

```
 sandbox network (no internet, LAN or host)
┌──────────────────────────────┐
│ dev: you, Claude, npm code   │──▶ claude-proxy ──▶ api.anthropic.com
│ holds only a placeholder     │    adds the real key
│                              │──▶ egress ────────▶ hosts in allowlist.txt
└──────────────────────────────┘
```
This is a personal project to have an easy to deploy devcontainer to isolate
Claude, and other tools or projects as much as possible from the host
environment.

This is very much a work in progress, and may or may not work at the moment.
It has been developed with Claude's help, although not directly yet as I am
still getting the container set up!

It is intended to be usable with either standard docker runc, or docker with
Kata.

It is being built and tested on Fedora Workstation 45.
Requirements:
- docker
- docker compose
- kata-runtime for better isolation (optional, remove the compose.kata.conf from
  devcontainer.json if not using kata)
  - kata requires manual installation as the fedora repository version (3.x) is
    too old to work with current docker releases (28+).


## Start

Needs Docker Engine 28+ or a current Docker Desktop, with Compose v2.

1. On the host: `.devcontainer/set-token.sh --login` (Claude subscription), or
   run it without `--login` to paste a token you already have.
   For a Console API key, also change the one line marked in `compose.yaml`.
2. Open the folder in VS Code or Zed and choose "Reopen/Open in Container".
3. Inside, run `bash .devcontainer/verify.sh`, then `claude`.

### Keyring option

`set-token.sh --keyring` (also works with `--login`) stores the token in the
system keyring instead of a file: `secret-tool` on Linux (package
`libsecret-tools`), `security` on macOS. Each time the sandbox starts,
`fetch-token.sh` (devcontainer `initializeCommand`, runs on the host) reads it
and writes a runtime copy to `~/.config/claude-sandbox/run/token`, which is what
`claude-proxy` mounts. On Linux that path is a symlink into `$XDG_RUNTIME_DIR`
(tmpfs, gone at logout). On macOS it is a 0600 file on disk, so the keyring
protects the token at rest only. Windows is not supported. Rename this folder to
`.devcontainer` to use it, since `initializeCommand` and the mounts assume that name.

Without `--keyring`, the token is stored in a file and copied to the same
runtime path at start.

The token is stored in `~/.config/claude-sandbox/token` on the host. It survives
rebuilds and is shared by all projects that use this setup. Don't run `/login`
inside the sandbox. It is disabled, and its network access is blocked.

## VS Code: do this once on the host

VS Code forwards your SSH agent and git credentials into dev containers. Code in
the sandbox could then use them. Add to your **user** settings:

```json
"dev.containers.copyGitConfig": false,
"dev.containers.gitCredentialHelperConfigLocation": "none"
```

and start it without the agent: `env -u SSH_AUTH_SOCK code .`
(Windows: stop the "OpenSSH Authentication Agent" service.)
`postAttachCommand` also deletes the forwarded sockets, but malware that is
already running could get there first.

## Everyday changes

| To | Do this on the host |
|---|---|
| Allow a host | edit `egress/allowlist.txt`, then `docker restart <project>_devcontainer-egress-1` |
| Change the token | `set-token.sh`, then `docker restart <project>_devcontainer-claude-proxy-1` |
| See what was blocked | `docker logs <project>_devcontainer-egress-1` (`TCP_DENIED`) |
| Update Claude and Ubuntu | rebuild without cache |
| Wipe sandbox state | remove the containers and the `<project>_devcontainer_claude-state` volume |

`.devcontainer` is read-only inside the sandbox, so edit it on the host.

npm install scripts are off, and package versions under 3 days old are refused.
If a package you trust needs its script:
`NPM_CONFIG_IGNORE_SCRIPTS=false npm rebuild <package>`

## What this does not stop

- **Spending your quota.** Malicious code can't read the key, but it can send
  requests through `claude-proxy` while the sandbox runs. Set a spend limit on
  API keys, and watch `docker logs` for that container.
- **Leaking source code.** Any allowed host can receive data, and so can the
  Claude API itself. Keep the allowlist short and other secrets (`.env`) out of
  the project folder.
- **Poisoned project files.** The project is writable. `.git/hooks`,
  `.git/config`, `package.json` scripts and so on can carry code that runs when
  *you* use them on the host. Run git and builds inside the sandbox.
- **The editor.** VS Code trusts its remote side, so a compromised container can
  attack the VS Code window. For untrusted repos, use a plain terminal:
  `docker exec -it -u dev <project>_devcontainer-dev-1 zsh`
- **Kernel bugs.** A container is not a VM. For hostile code, use a VM.


-------

## Explanation:
I'll build this so the real credential never enters the dev container. A separate proxy container will hold it. First I'm checking the current Claude Code, Zed and VS Code behaviour this depends on, and what I can test here.

The safety check objected to a small cleanup command in my throwaway test container. I don't need it, so I'm dropping that step and running the rest.

I've built the `.devcontainer`, and your real Claude key never enters the sandbox, so a malicious npm package has no key to steal. Unzip `claude-devcontainer.zip` into your project root.

## How it works
Claude Code's docs warn that a dev container can't protect credentials stored inside it. So there are three containers, all built from one Dockerfile on `ubuntu:latest`:

- **`dev`**: Claude, zsh, Oh My Zsh, nvim and Node run here, without root or extra privileges. It holds only the word `placeholder` instead of a key.
- **`claude-proxy`**: holds the real key and adds it to requests going to Anthropic. The key is stored on your host, outside the project, so it survives rebuilds.
- **`egress`**: the firewall. `dev` has no route to the internet, your LAN or your host, and can only reach the sites in `allowlist.txt`.

The sandbox can't edit `.devcontainer`. npm install scripts are off, and package versions less than 3 days old are refused.

## Start
You need Docker Engine 28 or newer.
1. On the host, run `.devcontainer/set-token.sh --login`. For an API key, leave off `--login` and change the one line marked in `compose.yaml`.
2. Open the folder in the container from VS Code or Zed.
3. Inside, run `bash .devcontainer/verify.sh`, then `claude`.

## What I tested
- **Working:** I started it with the official dev container CLI. All the sandbox checks passed, npm installs worked, and Claude started without asking for a login. A fake key was added correctly for both subscription tokens and API keys.
- **Not tested:** the VS Code and Zed apps themselves, `--login`, a real key, or the download steps for Claude's apt package and the Node image, which were blocked here.

## Remaining risks
- **VS Code shares your SSH agent:** if an SSH agent is running on your machine, VS Code forwards it into the container automatically. The README has the one-time host settings to stop this.
- **Quota:** malicious code can't read the key, but it can use up your Claude quota while the sandbox is running.
- **Source code:** it can still leak through any allowed site, or through Claude's API. GitHub is off by default for this reason; uncomment it in `allowlist.txt` if you need it.
- **Project files:** the sandbox can change things like `.git/hooks`, so run git and builds inside it, not on the host.
- **Hostile code:** a container is weaker than a VM. Use a VM for code you believe is malicious.



## How to get a real key without going through /login
There are two ways, and you do both on your **host**, not inside the sandbox. Which one depends on how you pay for Claude.

## Claude subscription (Pro, Max, Ultra, Team or Enterprise)
This uses your plan, with no separate API bill.

1. Run this from your project folder:
   ```bash
   .devcontainer/set-token.sh --login
   ```
   It runs `claude setup-token` in a throwaway container, so you don't need Claude installed on the host.
2. Open the link it shows, approve access, and paste the code back if it asks for one.
3. Copy the `sk-ant-oat…` token it prints, then paste it at the `Paste token` prompt. Nothing appears as you paste.

You still approve once in the browser, but the token then lasts a year. If you already have Claude on the host, you can run `claude setup-token` yourself, then `.devcontainer/set-token.sh` without `--login`.

I couldn't test `--login` here, so if it fails, use that second route.

## API key (no Claude Code login at all)
This is billed per use, separately from any subscription.

1. Sign in at [platform.claude.com](https://platform.claude.com), create an API key, and copy the `sk-ant-api…` value. Set a spend limit there too, because code in the sandbox can use up your quota even though it can't read the key.
2. Run `.devcontainer/set-token.sh` and paste the key.
3. In `.devcontainer/compose.yaml`, replace this line:
   ```yaml
   CLAUDE_CODE_OAUTH_TOKEN: placeholder
   ```
   with this one:
   ```yaml
   ANTHROPIC_AUTH_TOKEN: placeholder
   ```
   Leave the word `placeholder` as it is. The real key never goes in this file.

## Then
Open or rebuild the container and run `claude`. If you only replaced a token while the sandbox was running, restart its proxy instead:

```bash
docker restart <project>_devcontainer-claude-proxy-1
```

Don't paste the key into this chat, a `.env` file or anything else in the project folder, because the sandbox can read everything in that folder.

Source: [Claude Code authentication docs](https://code.claude.com/docs/en/authentication.md)
