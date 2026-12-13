# Security

Lumen is often used to run code its host does not trust, for example in
admin systems. A script loaded through Lumen should not be able to:

- reach Lumen's own internals or its module environment;
- change what other scripts loaded without an environment see;
- reach the host's environments through `getfenv`/`setfenv` when it was
  loaded without an environment.

(`_G` and `shared` are shared between scripts on purpose, as in Roblox, and
an environment you pass yourself is as isolated as you make it.)

## Reporting a problem

If you find a way around any of the above, please do not open a public
issue. Use **Report a vulnerability** on the repository's
[Security tab](https://github.com/DrewBokman/Lumen/security) instead, with a
script that shows the problem.

## Supported versions

Fixes go into the latest release only. Update to it if you run untrusted
code through Lumen.
