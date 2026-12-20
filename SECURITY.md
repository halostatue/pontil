# Pontil Security

## LLM-Generated Security Report Policy

Absolutely no security reports will be accepted that have been generated
solely by LLM agents. There must be a human that confirms the issue.

## Supported Versions

Security reports are accepted for the most recent major release with support
for the previous major version ending immediately.

Pontil supports the three most recent major versions of Gleam (currently 1.17,
1.18, and 1.19) with the latest patch release for those versions.

Pontil projects supporting JavaScript targets are tested on Node 24, Node 26,
the latest Bun, and the latest Deno. Pontil projects supporting Erlang targets
are tested against OTP 27, 28, and 29.

## Reporting a Vulnerability

Create a [private vulnerability report][advisory] with GitHub.

[advisory]: https://github.com/halostatue/pontil/security/advisories/new
