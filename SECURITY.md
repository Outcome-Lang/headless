# Security

## Reporting a problem

Please do not open a public issue. Use **Report a vulnerability** in this repository's Security tab: only the maintainers see it. Say what an attacker can do, how to reproduce it, the commit, and the operating system. We aim to answer within 72 hours, and agree with you on when to publish.

A problem in the compiler, the proofs, the server or the Wasm host of [`outcome-lang`](https://github.com/Outcome-Lang) can be reported here as well; say so in the title.

Fixes go to the latest commit of `main` only.

## What the host holds

- A program's SQL works on the database it opened, and on no other file.
- HTTP requests go only to public addresses. The address is looked up and checked once and the connection goes to that address, at every redirect too.
- A part of a bundle that is not the one that was exported is refused before it is compiled.
- The commands a program runs get common environment variables only, not the host's, and end with it.

[headless/README.md](headless/README.md) has the details.

## What it does not

- Programs can run commands with the rights of the host's user, and a command can read what that user can and make its own network connections. The limits above are on what a program does through the host, so run programs you do not trust in a container or a virtual machine.
- A bundle's digests show that its parts belong together, not who made it. They are not a signature.
- Compiled caches are native code and are not checked. Keep the cache folder writable by the host's user alone.
- A command that makes a session of its own can outlive the program.

## Settings that take a protection away

- `OL_HEADLESS_ALLOW_INTERNAL=HOST:PORT,...` lets programs reach these internal endpoints, and `OL_HEADLESS_ALLOW_PRIVATE_NET=1` every one.
- `OL_HOST_ENV_ALLOW=NAME,...` hands commands these variables, and `OL_HOST_ENV_INHERIT=1` all of the host's, secrets included.
