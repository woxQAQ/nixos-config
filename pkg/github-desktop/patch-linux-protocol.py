"""Teach GitHub Desktop's bundled main.js to accept protocol URLs on Linux.

Upstream registers the OAuth callback scheme through a .desktop entry
(`Exec=github-desktop %u`), so the URL arrives as a plain argv element. The
released 3.6.x main process only ever inspected `--cli-open`/`--cli-clone`,
and `app.on('open-url')` is macOS-only (Electron never emits it on Linux),
so the callback URL was dropped and sign-in could never complete.

desktop/desktop gained the Linux branch after 3.6.12-beta2 (see
`isLinuxProtocolLaunch` in app/src/main-process/main.ts). Until a release
carries it we splice the same logic into the minified bundle: locate the
protocol-URL handler that the `open-url` listener wraps by its log string and
brace boundaries, expose it, and let the command line handler dispatch to it.

The edit matches AST-like JS structure and string literals via regex rather than
hardcoding minified identifier names, and is intentionally a no-op when the fix
is already present.

This file is invoked by default.nix, not by users.
"""

import re
import sys

IDENT = r"[A-Za-z_$][\w$]*"

# Match the anonymous protocol-URL handler passed to `open-url`:
#   function(<arg>){log.info("Processing protocol url");...}
HANDLER_HEAD_RE = re.compile(
    rf'function\((?P<arg>{IDENT})\)\{{log\.info\("Processing protocol url"\);'
)

# Match the minified command line handler structurally by its invariant option
# keys and action kinds, capturing all minified identifiers dynamically.
CLI_HANDLER_RE = re.compile(
    rf"async function (?P<fn>{IDENT})\((?P<argv>{IDENT})\)\{{"
    rf'const (?P<opts>{IDENT})=(?P<parse>{IDENT})\(\)\((?P=argv),\{{\s*boolean:\["protocol-launcher"\]\s*\}}\);'
    rf'"string"==typeof (?P=opts)\["cli-open"\]\?(?P<dispatch>{IDENT})\(\{{kind:"open-repository",path:(?P=opts)\["cli-open"\]\}}\):'
    rf'"string"==typeof (?P=opts)\["cli-clone"\]&&(?P=dispatch)\(\{{kind:"clone-url",url:(?P=opts)\["cli-clone"\],'
    rf'branch:"string"==typeof (?P=opts)\["cli-branch"\]\?(?P=opts)\["cli-branch"\]:void 0\}}\)\}}'
)


# Failure modes are reported with a non-zero exit so the Nix build stops
# instead of silently producing a package that still cannot sign in.
def fail(message):
    sys.stderr.write(f"patch-linux-protocol: {message}\n")
    sys.exit(1)


def find_matching_brace(text, open_idx):
    """Return the index of the '}' matching the '{' at `open_idx`."""
    depth = 0
    in_string = None
    escaped = False
    for i in range(open_idx, len(text)):
        ch = text[i]
        if in_string is not None:
            if escaped:
                escaped = False
            elif ch == "\\":
                escaped = True
            elif ch == in_string:
                in_string = None
            continue
        if ch in ('"', "'", "`"):
            in_string = ch
        elif ch == "{":
            depth += 1
        elif ch == "}":
            depth -= 1
            if depth == 0:
                return i
    return -1


path = sys.argv[1]
with open(path, encoding="utf-8") as f:
    source = f.read()

if "isLinuxProtocolLaunch" in source or "__gdHandleAppURL" in source:
    # Upstream already handles this, or a previous run patched the bundle.
    sys.exit(0)

head_matches = list(HANDLER_HEAD_RE.finditer(source))
if len(head_matches) != 1:
    fail(
        f"expected 1 protocol URL handler head, found {len(head_matches)}; "
        "upstream bundle shape changed"
    )
head_match = head_matches[0]
arg_name = head_match.group("arg")
open_brace = source.index("{", head_match.start())
close_brace = find_matching_brace(source, open_brace)
if close_brace < 0:
    fail("could not locate the closing brace of the protocol URL handler")

start = head_match.start()
end = close_brace + 1
handler = source[start:end]
if ".sendURLAction(" not in handler:
    fail("located handler does not dispatch sendURLAction; upstream bundle changed")

# Keep everything after the opening brace, including the closing one, so the
# spliced body stays a self-contained function body.
body = source[open_brace + 1 : end]

# Replace the anonymous handler with a reference to a global so that both the
# command line handler and the `open-url` listener can reach it. Ordering
# matters: the CLI handler runs during module evaluation, before any
# declaration we could prepend, so the reference has to be resolved lazily
# rather than declared textually earlier.
source = source[:start] + "globalThis.__gdHandleAppURL" + source[end:]

cli_matches = list(CLI_HANDLER_RE.finditer(source))
if len(cli_matches) != 1:
    fail(
        f"expected 1 CLI handler, found {len(cli_matches)}; "
        "upstream bundle shape changed"
    )
cli_match = cli_matches[0]
g = cli_match.groupdict()

# The handler is reached from the initial launch, the second-instance event and
# (should Electron ever emit it here) `open-url`. De-duplicating inside the
# handler keeps every entry point idempotent, so the renderer is not asked to
# act on the same callback more than once.
handler_def = (
    f"globalThis.__gdHandleAppURL=function({arg_name}){{"
    f"if(globalThis.__gdSeen==={arg_name})return;"
    f"globalThis.__gdSeen={arg_name};" + body
)

new_cli_handler = (
    f"async function {g['fn']}({g['argv']}){{"
    f"if(!globalThis.__gdHandleAppURL){handler_def};"
    f'const {g["opts"]}={g["parse"]}()({g["argv"]},{{boolean:["protocol-launcher"]}}),'
    '__gdP=["x-github-client://","x-github-desktop-dev-auth://","x-github-desktop-auth://"],'
    f"__gdU={g['argv']}.find(a=>__gdP.some(p=>a.startsWith(p)));"
    'if(typeof __gdU==="string"){'
    "try{new URL(__gdU),globalThis.__gdHandleAppURL(__gdU)}catch(_){}"
    "return}"
    f'"string"==typeof {g["opts"]}["cli-open"]?{g["dispatch"]}({{kind:"open-repository",path:{g["opts"]}["cli-open"]}}):'
    f'"string"==typeof {g["opts"]}["cli-clone"]&&{g["dispatch"]}({{kind:"clone-url",url:{g["opts"]}["cli-clone"],'
    f'branch:"string"==typeof {g["opts"]}["cli-branch"]?{g["opts"]}["cli-branch"]:void 0}})}}'
)

source = source[: cli_match.start()] + new_cli_handler + source[cli_match.end() :]

with open(path, "w", encoding="utf-8") as f:
    f.write(source)
