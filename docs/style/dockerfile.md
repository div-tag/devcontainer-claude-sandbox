# Style guide: Dockerfile

## Adopted guide

[Docker build best practices](https://docs.docker.com/build/building/best-practices/), with these overrides:

- The base image is `ubuntu:latest` on purpose (see `docs/decisions.md`). Other tags are not pinned by default, so `DL3007`, `DL3008`, and `DL3016` are ignored in `.hadolint.yaml`, each with a comment.

## Tooling

- `hadolint` with `.hadolint.yaml`, run by `tests/test-lint.sh`.

## Conventions

- Group steps under comment banners. Linters and Node tools stay in their own marked sections so they can be split out.
- Chain related commands in one `RUN` with `&&`, clean apt lists in the same layer, and use `--no-install-recommends`.
- Support both amd64 and arm64 for any downloaded binary.
- Tools installed here must appear on the `# DOC-TOOLS:` line and be explained in `docs/decisions.md`.
- End with a non-root `USER`.

## Documentation

- Explain anything non-obvious (why a package, why an ignore) in a comment.
- Record base-image and tooling decisions in `docs/decisions.md`.

## Examples

Good:

```dockerfile
RUN apt-get update \
    && apt-get install -y --no-install-recommends curl \
    && rm -rf /var/lib/apt/lists/*
```

Bad:

```dockerfile
RUN apt-get update
RUN apt-get install -y curl
```
