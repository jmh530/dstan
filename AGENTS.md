# DStan development

- Keep the public entry point at `import dstan`. Put dynamic symbols and foreign ownership details in private implementation code.
- DStan is an independent in-process interface to Stan through released TinyStan distributions. Keep CmdStanD separate. BridgeStan, a multi-backend layer and new inference algorithms are outside the initial release.
- Use the shared D compiler inventory, verify the selected executable, and pass its full path to DUB. Compare Windows and WSL using matching releases. Keep generated models for each platform in separate directories.
- Run `dub test` without a TinyStan installation. Use the integration command in the README for changes to compilation, loader behavior, ownership, sizing or sampling. Keep Ddoc examples and unit tests beside the declarations they exercise.
- The supported ABI is TinyStan 0.3.3. Update both upstream headers and their notice together, compare them to the release, and validate the C probe and real models before expanding compatibility.
- Document pointer ownership, retention and bounds before widening a trusted boundary. Preserve the upstream draw order. Keep Mir optional.
- Keep inference, result access, data serialization and core statistics usable with native D and Phobos alone. Keep Mir dependencies in optional examples or extensions with their own DUB manifests. Test the core independently and preserve layouts that support borrowed numerical views.
- Record verified platforms in the README and architecture notes. Keep future features in the roadmap. License original DStan contributions under BSD-3-Clause and retain upstream notices with vendored code.
- Before a PR merges, include its release checklist updates on the same branch. Record the change and the verification results available during review.
- During authorized post-merge cleanup, verify the integrated tree, synchronize local master, remove only completed branches and worktrees, and retain active work and reusable toolchains/model caches. Report merge verification in chat.
