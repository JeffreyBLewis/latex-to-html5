# latex-to-html5

A shell script that converts LaTeX documents — including those with TikZ graphics — to
self-contained HTML5.  Math is rendered as MathML (or optionally MathJax) and every
TikZ picture becomes an inline SVG, so no plugins or extra servers are needed.

## Quick start

```bash
./latex-to-html5.sh "Lesson 7a-1 Cts vs Discrete RV.tex"
# → Lesson_7a-1_Cts_vs_Discrete_RV.html  (plus matching .css and .svg files)
```

Open the resulting `.html` file in any modern browser.

## How it works

The script uses **make4ht** (the standard LaTeX-to-HTML build tool, part of TeX Live)
and handles TikZ via one of two pipelines, chosen automatically:

### Method A — DVI pipeline *(default)*

```
latex  →  DVI  →  tex4ht (HTML)  +  dvisvgm (SVGs)
```

Each `tikzpicture` environment is extracted and converted to an SVG file by
`dvisvgm`.  Ghostscript is used to interpret the PostScript specials that TikZ
emits in DVI mode, so it must be installed (see Dependencies).

Works for the vast majority of TikZ code.

### Method B — PDF-externalize pipeline

```
pdflatex -shell-escape + \tikzexternalize  →  per-figure PDFs
    →  dvisvgm --pdf (or pdf2svg)  →  SVG files
    →  patched source (\includegraphics)  →  make4ht  →  HTML5
```

Used automatically when the source contains features that require the PDF driver:
`\shade`, `fill opacity`, `transparency group`, `\pgfplotsset`, `\addplot`,
`\begin{axis}`.

Handles pgfplots, shadings, transparency, and other pdflatex-only TikZ features.

## Dependencies

All required tools are bundled in **MacTeX** (macOS) or **TeX Live Full**
(Linux).  Ghostscript must be installed separately on macOS.

### Required

| Tool | Purpose | Part of |
|------|---------|---------|
| `make4ht` | LaTeX → HTML5 build driver | MacTeX / TeX Live |
| `tex4ht` | LaTeX → HTML converter | MacTeX / TeX Live |
| `dvisvgm` | DVI / PDF → SVG converter | MacTeX / TeX Live |
| `latex` / `pdflatex` | LaTeX compiler | MacTeX / TeX Live |
| Ghostscript (`gs`) | PostScript → SVG (for Method A) | separate install |

### Optional

| Tool | Purpose |
|------|---------|
| `lualatex` | Alternative engine (`-e lualatex`) | MacTeX / TeX Live |
| `xelatex` | Alternative engine (`-e xelatex`) | MacTeX / TeX Live |
| `pdf2svg` | Faster PDF → SVG for Method B | separate install |

### Installation

**macOS (Homebrew)**
```bash
brew install --cask mactex      # TeX Live + make4ht + dvisvgm
brew install ghostscript        # required for TikZ PostScript specials
brew install pdf2svg            # optional, faster PDF→SVG in method B
```

**Ubuntu / Debian**
```bash
sudo apt install texlive-full ghostscript
# pdf2svg optional:
sudo apt install pdf2svg
```

**Fedora / RHEL**
```bash
sudo dnf install texlive-scheme-full ghostscript
```

## Usage

```
./latex-to-html5.sh [OPTIONS] input.tex [output_dir]
```

If `output_dir` is omitted, output is written to the same directory as `input.tex`.

### Options

| Option | Description |
|--------|-------------|
| `-h`, `--help` | Show help |
| `-m`, `--method METHOD` | `dvi` \| `pdf-ext` \| `auto` (default: `auto`) |
| `-e`, `--engine ENGINE` | `latex` \| `lualatex` \| `xelatex` (default: `latex`) |
| `--mathjax` | Use MathJax CDN for math (requires internet in browser) |
| `--mathml` | Use MathML for math — default |
| `-v`, `--verbose` | Print full make4ht output |
| `-k`, `--keep-temp` | Preserve the temporary build directory |

### Examples

```bash
# Basic conversion
./latex-to-html5.sh lecture.tex

# Write output to a separate directory
./latex-to-html5.sh lecture.tex ./html/

# Force the PDF-externalize method (pgfplots, shadings, transparency)
./latex-to-html5.sh -m pdf-ext slides.tex

# Use lualatex engine with MathJax rendering
./latex-to-html5.sh -e lualatex --mathjax notes.tex

# Debug a failed conversion (keeps build directory, shows full log)
./latex-to-html5.sh -v -k broken.tex
```

### Output files

For an input named `My Document.tex` the script produces:

| File | Contents |
|------|----------|
| `My_Document.html` | HTML5 page (spaces → underscores) |
| `My_Document.css` | tex4ht stylesheet |
| `My_Document0x.svg`, `…1x.svg`, … | One SVG per TikZ figure |
| `tikzfigs/*.svg` | (Method B only) externalized figure SVGs |

All files are written to `output_dir` and are referenced by relative paths, so
the whole directory can be served as-is or copied to a web server.

## Example

The `examples/` directory contains a real lecture note:

> **`examples/Lesson 7a-1 Cts vs Discrete RV.tex`**
> PS 200A — Probability and Inference for Social Science, UCLA
> Demonstrates: article class, TikZ drawing commands, `tikzlibrary{trees,matrix,
> decorations.pathreplacing}`, MathML math, subfigures.

Convert it with:

```bash
./latex-to-html5.sh "examples/Lesson 7a-1 Cts vs Discrete RV.tex" ./out/
open ./out/Lesson_7a-1_Cts_vs_Discrete_RV.html
```

## Troubleshooting

**TikZ figures appear blank or are missing**
Ghostscript is not being found by `dvisvgm`.  The script searches common Homebrew
and system paths and sets `LIBGS` automatically.  If your install is elsewhere,
set the variable before running:
```bash
export LIBGS=/path/to/libgs.dylib
./latex-to-html5.sh document.tex
```

**`! LaTeX Error: File '…sty' not found`**
The script copies `.sty`/`.cls` files from the same directory as the input `.tex`.
Place any custom style files alongside the source, or install the missing package
via `tlmgr install <package>`.

**Conversion fails with pdflatex-only TikZ features**
Force Method B:
```bash
./latex-to-html5.sh -m pdf-ext document.tex
```

**Math displays as raw MathML in older browsers**
Switch to MathJax (renders in all browsers, needs internet):
```bash
./latex-to-html5.sh --mathjax document.tex
```

## License

MIT
