#!/usr/bin/env bash
#
# latex-to-html5.sh — Convert LaTeX + TikZ documents to HTML5
#
# ─────────────────────────────────────────────────────────────────────────────
# STRATEGY
# ─────────────────────────────────────────────────────────────────────────────
#
# TikZ pictures cannot be rendered natively in HTML; they must become SVGs.
# This script supports two conversion pipelines:
#
#   [A] DVI pipeline  (default, fast)
#       latex → DVI → tex4ht + dvisvgm → HTML5 with SVG picture files
#       Works for the vast majority of TikZ code. Uses make4ht with the
#       "svg" tex4ht option so each tikzpicture becomes a standalone .svg.
#
#   [B] PDF-externalize pipeline  (fallback for pdflatex-only TikZ)
#       pdflatex -shell-escape + \tikzexternalize → per-figure PDFs
#       → dvisvgm --pdf or pdf2svg → SVG files
#       → patched source (\includegraphics instead of tikzpicture) → make4ht
#       Slower but handles TikZ that requires PDF-mode drivers (shadings,
#       transparency, pgfplots with PDF-only renderers, etc.).
#
# ─────────────────────────────────────────────────────────────────────────────
# USAGE
# ─────────────────────────────────────────────────────────────────────────────
#   ./latex-to-html5.sh [OPTIONS] input.tex [output_dir]
#
# OPTIONS:
#   -h, --help              Show this help message
#   -m, --method METHOD     dvi | pdf-ext | auto (default: auto)
#   -e, --engine ENGINE     latex | lualatex | xelatex (default: latex)
#   --mathjax               Use MathJax CDN for math (needs internet)
#   --mathml                Use MathML for math (default)
#   -v, --verbose           Print full make4ht output
#   -k, --keep-temp         Keep the temporary build directory
#
# EXAMPLES:
#   ./latex-to-html5.sh "Lesson 7a-1 Cts vs Discrete RV.tex"
#   ./latex-to-html5.sh -e lualatex --mathjax notes.tex ./html/
#   ./latex-to-html5.sh -m pdf-ext complex-tikz.tex
#
# ─────────────────────────────────────────────────────────────────────────────
# DEPENDENCIES  (all included in MacTeX / TeX Live Full)
# ─────────────────────────────────────────────────────────────────────────────
#   Required:  make4ht  tex4ht  dvisvgm  latex  pdflatex
#   Optional:  pdf2svg  (brew install pdf2svg)  — faster PDF→SVG for method B
#
#   Install:
#     macOS:          brew install --cask mactex
#     Ubuntu/Debian:  sudo apt install texlive-full
#     Fedora:         sudo dnf install texlive-scheme-full
# ─────────────────────────────────────────────────────────────────────────────

set -euo pipefail

# ── Defaults ──────────────────────────────────────────────────────────────────
SCRIPT_NAME="$(basename "$0")"
METHOD="auto"       # auto | dvi | pdf-ext
ENGINE="latex"      # latex | lualatex | xelatex
MATH_MODE="mathml"  # mathml | mathjax
VERBOSE=false
KEEP_TEMP=false
BUILD_SUBDIR=".latex_html5_build"

# ── ANSI colours ──────────────────────────────────────────────────────────────
RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'
BLUE='\033[0;34m'; BOLD='\033[1m'; NC='\033[0m'

log()     { printf "${BLUE}[info]${NC}  %s\n" "$*"; }
warn()    { printf "${YELLOW}[warn]${NC}  %s\n" "$*" >&2; }
error()   { printf "${RED}[error]${NC} %s\n" "$*" >&2; }
success() { printf "${GREEN}[done]${NC}  %s\n" "$*"; }
verbose() { $VERBOSE && printf "        %s\n" "$*" || true; }
die()     { error "$1"; exit 1; }

# ── Usage ─────────────────────────────────────────────────────────────────────
usage() {
  cat <<EOF
${BOLD}Usage:${NC} $SCRIPT_NAME [OPTIONS] input.tex [output_dir]

Converts LaTeX documents (including TikZ graphics) to HTML5.

${BOLD}OPTIONS:${NC}
  -h, --help              Show this help
  -m, --method METHOD     dvi | pdf-ext | auto   (default: auto)
  -e, --engine ENGINE     latex | lualatex | xelatex  (default: latex)
  --mathjax               MathJax CDN for math rendering (needs internet)
  --mathml                MathML for math rendering (default)
  -v, --verbose           Full make4ht output
  -k, --keep-temp         Preserve the temporary build directory

${BOLD}METHOD DETAILS:${NC}
  dvi       DVI pipeline via make4ht + dvisvgm. Fast; works for most TikZ.
  pdf-ext   PDF externalize pipeline. Slower; needed for shading/transparency.
  auto      Uses 'dvi'; switches to 'pdf-ext' if pdflatex-only features detected.

${BOLD}EXAMPLES:${NC}
  $SCRIPT_NAME "Lesson 7a-1 Cts vs Discrete RV.tex"
  $SCRIPT_NAME -e lualatex --mathjax lecture.tex ./output/
  $SCRIPT_NAME -m pdf-ext -v tricky.tex
EOF
}

# ── Argument parsing ──────────────────────────────────────────────────────────
positional=()
while [[ $# -gt 0 ]]; do
  case "$1" in
    -h|--help)      usage; exit 0 ;;
    -m|--method)    METHOD="$2";  shift 2 ;;
    -e|--engine)    ENGINE="$2";  shift 2 ;;
    --mathjax)      MATH_MODE="mathjax"; shift ;;
    --mathml)       MATH_MODE="mathml";  shift ;;
    -v|--verbose)   VERBOSE=true; shift ;;
    -k|--keep-temp) KEEP_TEMP=true; shift ;;
    --)             shift; positional+=("$@"); break ;;
    -*)             die "Unknown option: $1  (use -h for help)" ;;
    *)              positional+=("$1"); shift ;;
  esac
done

[[ ${#positional[@]} -eq 0 ]] && { usage; exit 1; }

INPUT_TEX="${positional[0]}"
OUTPUT_DIR="${positional[1]:-}"

# ── Resolve paths ─────────────────────────────────────────────────────────────
[[ -f "$INPUT_TEX" ]] || die "File not found: $INPUT_TEX"
INPUT_TEX="$(cd "$(dirname "$INPUT_TEX")" && pwd)/$(basename "$INPUT_TEX")"
INPUT_DIR="$(dirname "$INPUT_TEX")"
BASE_NAME="$(basename "$INPUT_TEX" .tex)"   # may contain spaces — quoted throughout

if [[ -z "$OUTPUT_DIR" ]]; then
  OUTPUT_DIR="$INPUT_DIR"
else
  mkdir -p "$OUTPUT_DIR"
  OUTPUT_DIR="$(cd "$OUTPUT_DIR" && pwd)"
fi

# ── Dependency check ──────────────────────────────────────────────────────────
check_deps() {
  log "Checking dependencies..."
  local missing=()
  for cmd in make4ht tex4ht dvisvgm "$ENGINE"; do
    command -v "$cmd" &>/dev/null || missing+=("$cmd")
  done
  if [[ ${#missing[@]} -gt 0 ]]; then
    error "Missing required tools: ${missing[*]}"
    echo "  macOS:   brew install --cask mactex"
    echo "  Ubuntu:  sudo apt install texlive-full"
    exit 1
  fi
  command -v pdf2svg  &>/dev/null && verbose "pdf2svg found"  || verbose "pdf2svg not found (will use dvisvgm --pdf)"
  success "Dependencies OK"
}

# ── Auto-detect method ────────────────────────────────────────────────────────
auto_detect_method() {
  # Features that definitively require PDF mode (pdflatex/lualatex driver):
  #   \shade / \shadedraw, fill opacity=, transparency group, pgfplots axis env
  # Strip LaTeX comment lines (starting with %) before checking.
  if grep -v '^[[:space:]]*%' "$INPUT_TEX" 2>/dev/null \
      | grep -qE '\\shade|fill=[^,}]*opacity|transparency group|\\pgfplotsset|\\addplot|\\begin\{axis\}'; then
    echo "pdf-ext"
  else
    echo "dvi"
  fi
}

# ── Build directory setup ─────────────────────────────────────────────────────
setup_build_dir() {
  BUILD_DIR="$INPUT_DIR/$BUILD_SUBDIR"
  rm -rf "$BUILD_DIR"
  mkdir -p "$BUILD_DIR"

  # Copy the main .tex and any local support files the document might include
  cp "$INPUT_TEX" "$BUILD_DIR/"
  for ext in sty cls bib bst cfg tex png jpg jpeg eps svg pdf; do
    for f in "$INPUT_DIR"/*."$ext"; do
      [[ -f "$f" ]] && [[ "$f" != "$INPUT_TEX" ]] && cp "$f" "$BUILD_DIR/" 2>/dev/null || true
    done
  done

  # Copy subdirectories commonly referenced by \graphicspath (graphs/, images/, figs/)
  for subdir in graphs images figs figures img; do
    [[ -d "$INPUT_DIR/$subdir" ]] && cp -r "$INPUT_DIR/$subdir" "$BUILD_DIR/" || true
  done
}

# ── Ghostscript library detection ────────────────────────────────────────────
# dvisvgm needs libgs to interpret PostScript specials produced by TikZ's
# dvips driver. If LIBGS is not already set, try common install locations.
find_libgs() {
  [[ -n "${LIBGS:-}" ]] && return  # already set by environment

  local candidates=(
    /opt/homebrew/lib/libgs.dylib          # macOS Homebrew (Apple Silicon)
    /usr/local/lib/libgs.dylib             # macOS Homebrew (Intel)
    /usr/lib/x86_64-linux-gnu/libgs.so.10  # Ubuntu/Debian
    /usr/lib64/libgs.so.10                 # Fedora/RHEL
    /usr/lib/libgs.so.10
  )
  for lib in "${candidates[@]}"; do
    if [[ -f "$lib" ]]; then
      export LIBGS="$lib"
      verbose "Found Ghostscript library: $lib"
      return
    fi
  done
  warn "Ghostscript library not found — TikZ PostScript specials may render blank."
  warn "Install GS: brew install ghostscript  (macOS)  or  apt install ghostscript"
}

# ── METHOD A: DVI pipeline ────────────────────────────────────────────────────
# make4ht runs:  latex → tex4ht → t4ht (HTML) + dvisvgm (SVG pictures)
# TikZ pictures become separate SVG files (Ghostscript handles PS specials).
run_dvi_method() {
  log "Method: DVI  (latex + dvisvgm → HTML5)"

  find_libgs   # sets LIBGS so dvisvgm can handle PostScript specials

  local tex4ht_opts
  [[ "$MATH_MODE" == "mathjax" ]] && tex4ht_opts="svg,mathjax" || tex4ht_opts="svg,mathml"

  local make4ht_cmd="make4ht -f html5 --utf8 --shell-escape"
  [[ "$ENGINE" == "lualatex" ]] && make4ht_cmd="$make4ht_cmd -l"
  [[ "$ENGINE" == "xelatex"  ]] && make4ht_cmd="$make4ht_cmd -x"

  verbose "tex4ht options: $tex4ht_opts"

  cd "$BUILD_DIR"
  if $VERBOSE; then
    $make4ht_cmd "$BASE_NAME.tex" "$tex4ht_opts"
  else
    $make4ht_cmd "$BASE_NAME.tex" "$tex4ht_opts" 2>&1 \
      | grep -E "^(!|Error|Warning|make4ht)" || true
  fi
  cd - >/dev/null
}

# ── METHOD B: PDF-externalize pipeline ───────────────────────────────────────
# 1. Inject \tikzexternalize into a wrapper .tex
# 2. pdflatex -shell-escape  → tikzfigs/figure-N.pdf
# 3. dvisvgm --pdf  (or pdf2svg)  → tikzfigs/figure-N.svg
# 4. Python patches .tex: tikzpicture → \includegraphics{tikzfigs/figure-N.svg}
# 5. make4ht on patched .tex
run_pdf_ext_method() {
  log "Method: PDF-externalize  (pdflatex + tikzexternalize → SVG → HTML5)"

  local fig_dir="$BUILD_DIR/tikzfigs"
  mkdir -p "$fig_dir"

  # ── Step 1: Create wrapper that enables externalize ───────────────────────
  local wrapper="$BUILD_DIR/${BASE_NAME}_ext.tex"

  # Use Python to inject the tikzexternalize setup — avoids macOS/GNU sed differences.
  python3 - "$BUILD_DIR/$BASE_NAME.tex" "$wrapper" <<'INJECT_PY'
import re, sys
src = open(sys.argv[1], encoding='utf-8').read()

inject = (
    r'\usetikzlibrary{external}' + '\n'
    r'\tikzexternalize[prefix=tikzfigs/]'
)

# Inject right after \usepackage[...]{tikz}; otherwise before \begin{document}
m = re.search(r'(\\usepackage(?:\[.*?\])?\{tikz\})', src)
if m:
    pos = m.end()
    src = src[:pos] + '\n' + inject + src[pos:]
else:
    src = re.sub(r'(\\begin\{document\})', inject + '\n' + r'\1', src, count=1)

open(sys.argv[2], 'w', encoding='utf-8').write(src)
INJECT_PY

  # ── Step 2: Compile with tikzexternalize → per-figure PDFs ───────────────
  log "Phase 2a: Compiling TikZ figures to PDF..."
  local pdf_engine="pdflatex"
  [[ "$ENGINE" == "lualatex" ]] && pdf_engine="lualatex"
  [[ "$ENGINE" == "xelatex"  ]] && pdf_engine="xelatex"

  cd "$BUILD_DIR"
  # Two passes for cross-references; errors are tolerated (tikzexternalize may
  # cause a benign non-zero exit on the first pass).
  "$pdf_engine" -shell-escape -interaction=nonstopmode "${BASE_NAME}_ext.tex" >/dev/null 2>&1 || true
  "$pdf_engine" -shell-escape -interaction=nonstopmode "${BASE_NAME}_ext.tex" >/dev/null 2>&1 || true
  cd - >/dev/null

  local pdf_count
  pdf_count=$(find "$fig_dir" -name "*.pdf" 2>/dev/null | wc -l | tr -d ' ')

  if [[ "$pdf_count" -eq 0 ]]; then
    warn "No externalized TikZ PDFs generated — falling back to DVI method."
    run_dvi_method
    return
  fi

  log "Phase 2b: Converting $pdf_count TikZ PDF(s) to SVG..."

  while IFS= read -r -d '' pdf_file; do
    local base="${pdf_file%.pdf}"
    local svg_file="${base}.svg"
    verbose "  $(basename "$pdf_file") → $(basename "$svg_file")"

    if command -v pdf2svg &>/dev/null; then
      pdf2svg "$pdf_file" "$svg_file"
    elif dvisvgm --help 2>&1 | grep -q '\-\-pdf'; then
      dvisvgm --pdf --no-fonts --output="$svg_file" "$pdf_file" 2>/dev/null
    elif command -v inkscape &>/dev/null; then
      inkscape --export-plain-svg="$svg_file" "$pdf_file" 2>/dev/null
    else
      warn "Cannot convert $(basename "$pdf_file") — no pdf2svg, dvisvgm --pdf, or inkscape."
    fi
  done < <(find "$fig_dir" -name "*.pdf" -print0 | sort -z)

  # ── Step 3: Patch source — replace tikzpicture blocks with \includegraphics ─
  log "Phase 2c: Patching LaTeX source to use pre-built SVGs..."
  local patched="$BUILD_DIR/${BASE_NAME}_patched.tex"

  python3 - "$BUILD_DIR/$BASE_NAME.tex" "$patched" <<'PYEOF'
import re, sys

src  = open(sys.argv[1], encoding='utf-8').read()
dest = sys.argv[2]

counter = [0]

def replace_tikz(m):
    svg = f'tikzfigs/figure-{counter[0]}.svg'
    counter[0] += 1
    return f'\\includegraphics{{{svg}}}'

# Replace each complete tikzpicture environment (including optional args)
patched = re.sub(
    r'\\begin\{tikzpicture\}.*?\\end\{tikzpicture\}',
    replace_tikz,
    src,
    flags=re.DOTALL
)
open(dest, 'w', encoding='utf-8').write(patched)
print(f"  Replaced {counter[0]} tikzpicture environment(s).")
PYEOF

  # ── Step 4: Run make4ht on the patched file ────────────────────────────────
  log "Phase 2d: Generating HTML5 with make4ht..."

  local tex4ht_opts
  [[ "$MATH_MODE" == "mathjax" ]] && tex4ht_opts="mathml,mathjax" || tex4ht_opts="mathml"

  cd "$BUILD_DIR"
  if $VERBOSE; then
    make4ht -f html5 --utf8 "${BASE_NAME}_patched.tex" "$tex4ht_opts"
  else
    make4ht -f html5 --utf8 "${BASE_NAME}_patched.tex" "$tex4ht_opts" 2>&1 \
      | grep -E "^(!|Error|Warning|make4ht)" || true
  fi
  cd - >/dev/null

  # Rename output from the patched name back to the original base name
  local patched_html="$BUILD_DIR/${BASE_NAME}_patched.html"
  [[ -f "$patched_html" ]] && mv "$patched_html" "$BUILD_DIR/${BASE_NAME}.html" || true
}

# ── Embed SVG and CSS assets inline into the HTML ────────────────────────────
# Replaces <link rel="stylesheet" href="...css"> with <style> blocks and
# <img src="...svg"> with inline <svg> elements, producing a single self-
# contained HTML file with no external dependencies.
embed_assets() {
  local html_path="$1"
  local build_dir="$2"
  log "Embedding CSS and SVG assets inline..."

  python3 - "$html_path" "$build_dir" <<'EMBED_PY'
import sys, os, re

html_path = sys.argv[1]
build_dir = sys.argv[2]
html_dir  = os.path.dirname(os.path.abspath(html_path))

html = open(html_path, encoding='utf-8').read()

def resolve(href):
    """Return an absolute path for href, checking html dir then build dir."""
    for base in (html_dir, build_dir):
        p = os.path.normpath(os.path.join(base, href))
        if os.path.isfile(p):
            return p
    return None

# ── Inline <link rel="stylesheet" href="..."> ─────────────────────────────
css_count = 0

def inline_css(m):
    global css_count
    # Extract href value from whichever capture group matched
    href = m.group(1) or m.group(2)
    if not href:
        return m.group(0)
    path = resolve(href)
    if not path:
        return m.group(0)
    css = open(path, encoding='utf-8', errors='replace').read()
    css_count += 1
    return f'<style>\n{css}\n</style>'

# Match <link> tags that reference a stylesheet (href before or after rel)
html = re.sub(
    r'<link\b[^>]*\brel=["\']stylesheet["\'][^>]*\bhref=["\']([^"\']+)["\'][^>]*/?>',
    inline_css, html, flags=re.IGNORECASE)
html = re.sub(
    r'<link\b[^>]*\bhref=["\']([^"\']+\.css)["\'][^>]*\brel=["\']stylesheet["\'][^>]*/?>',
    inline_css, html, flags=re.IGNORECASE)

# ── Inline <img src="...svg"> ─────────────────────────────────────────────
svg_count = 0

def inline_svg(m):
    global svg_count
    full_tag = m.group(0)
    src = m.group(1)
    if not src.lower().endswith('.svg'):
        return full_tag
    path = resolve(src)
    if not path:
        return full_tag
    raw = open(path, encoding='utf-8', errors='replace').read()
    # Extract the <svg …>…</svg> block
    svg_m = re.search(r'(<svg\b[\s\S]*?</svg\s*>)', raw, re.IGNORECASE)
    if not svg_m:
        return full_tag
    svg = svg_m.group(1)
    # Carry over width/height/style/class from the <img> tag into <svg>
    svg_open_end = svg.index('>') + 1
    for attr in ('width', 'height', 'style', 'class'):
        attr_m = re.search(rf'\b{attr}=["\']([^"\']*)["\']', full_tag, re.IGNORECASE)
        if attr_m and not re.search(rf'\b{attr}\s*=', svg[:svg_open_end], re.IGNORECASE):
            svg = re.sub(r'^(<svg\b)', rf'\1 {attr}="{attr_m.group(1)}"',
                         svg, count=1, flags=re.IGNORECASE)
    svg_count += 1
    return svg

html = re.sub(
    r'<img\b[^>]*\bsrc=["\']([^"\']+)["\'][^>]*/?>',
    inline_svg, html, flags=re.IGNORECASE)

open(html_path, 'w', encoding='utf-8').write(html)
print(f'        Inlined {css_count} stylesheet(s) and {svg_count} SVG image(s).')
EMBED_PY
}

# ── Collect output ────────────────────────────────────────────────────────────
collect_output() {
  # make4ht replaces spaces in filenames with underscores.
  local safe_name="${BASE_NAME// /_}"

  # Prefer the primary file (matching the input name); fall back to largest HTML file.
  local html_file=""
  for candidate in \
      "$BUILD_DIR/${safe_name}.html" \
      "$BUILD_DIR/${BASE_NAME}.html"; do
    if [[ -f "$candidate" ]]; then
      html_file="$candidate"
      break
    fi
  done

  if [[ -z "$html_file" ]]; then
    # Fallback: pick the largest .html (skips tiny "page 2" stub files)
    html_file=$(find "$BUILD_DIR" -maxdepth 1 -name "*.html" \
                  -exec wc -c {} + 2>/dev/null \
                | sort -n | awk 'NR>1{last=$2} END{print last}')
  fi

  if [[ -z "$html_file" || ! -f "$html_file" ]]; then
    error "No HTML output found in $BUILD_DIR"
    error "Check $BUILD_DIR for make4ht log files."
    return 1
  fi

  local out_name="${safe_name}.html"
  cp "$html_file" "$OUTPUT_DIR/$out_name"

  # Inline all CSS and SVG so the output is fully self-contained
  embed_assets "$OUTPUT_DIR/$out_name" "$BUILD_DIR"

  success "Output: $OUTPUT_DIR/$out_name  (self-contained, no external assets)"
  echo ""
  echo "  Open:  open \"$OUTPUT_DIR/$out_name\""
}

# ── Main ──────────────────────────────────────────────────────────────────────
main() {
  log "Input:  $INPUT_TEX"
  log "Output: $OUTPUT_DIR"
  log "Math:   $MATH_MODE"

  check_deps

  if [[ "$METHOD" == "auto" ]]; then
    METHOD="$(auto_detect_method)"
    log "Auto-detected method: $METHOD"
  fi

  setup_build_dir

  case "$METHOD" in
    dvi)     run_dvi_method ;;
    pdf-ext) run_pdf_ext_method ;;
    *)       die "Unknown method: $METHOD  (use dvi | pdf-ext | auto)" ;;
  esac

  collect_output

  if ! $KEEP_TEMP; then
    rm -rf "$BUILD_DIR"
  else
    log "Build artifacts kept in: $BUILD_DIR"
  fi
}

main
