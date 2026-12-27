# AGENTS.md - Project Guidelines

A library of modules for sidera (`github.com/dihedron/sidera`). Its design is the spec `.specs/sidera-git-modules.md` of sidera, §10.

## Commands
* **Check:** `make check` (course preflight, the documentation of the modules, course test, shellcheck, and the tests of the manuals in `docs/`), as CI does. It needs sidera's LXD plugin (`sidera plugin install lxd@VERSION FILE`), for the tests of `lxd-nodes`: do not commit the `sidera.lock` that this writes, or every module applied from a clone would need the plugin
* **Manuals:** `make docs` builds `MODULE/manual.adoc` into `build/docs/sidera-module-NAME-manual-VERSION.pdf`, with aldvs in the `sidera` theme
* **Tests of one module:** `sidera course test cis/ubuntu-24.04`
* **Lab:** `lab/run.sh up|apply|verify|again|down` applies etcd, iam (openldap, keycloak and patroni, as clusters), kafka, openbao and patroni to LXD virtual machines (`lab/README.md`); about 10 minutes from nothing
* **Before committing:** `make secrets` (gitleaks and TruffleHog)

## Rules
1. **One directory per module, one product per module**: a module for a whole service loads those it needs. The courses to apply as they are have the same names everywhere (sidera's `.specs/sidera-lifecycle.md`): `setup.star`, `install.star`, `upgrade.star`, `uninstall.star` and `teardown.star`. Paths in `load` and in `src` start at the library's root.
2. **Tests first:** every module has `_test.star` tests of its logic against mocked operations (`mock.op`, `assert`), run with no host.
3. **Target-side shell:** scripts are POSIX `sh`, in files of their own next to the code (never built by string concatenation), checked with `shellcheck -s sh`.
4. **Parameters:** a course declares its parameters with `params()`, with defaults and a doc for each; secrets come from `secret()`, never as literals.
5. **Lab:** a module that installs a service is applied for real on an LXD lab before its release; long runs are overnight runs.
6. **Releases:** tags with semantic versions; a change of a module's parameters or behaviour is described in the release notes.
7. **Commits and PRs:** Conventional Commits; no secrets (`make secrets`).
8. **Manuals:** a module is not done without its manual, `MODULE/manual.adoc` (sidera's `.specs/sidera-docs.md` §1): what it does, what it needs, its settings, its functions, a course, its tests and its limits. `docs/docs_test.go` checks that it names every public function and every setting; a release attaches every manual as a PDF.
9. **Documentation in the source:** a person applies and calls a module without reading its code, with `sidera module show` and later the language server. So every module, function and constant is documented in the format of sidera's `.specs/sidera-language-server.md`: a first sentence, then `Args`, `Returns`, `Fails` and `Example`. Comments inside a function say why each step is there. `make check` fails when something is missing (`make strict`, which runs `sidera module show --strict` and needs sidera 0.18.0).
