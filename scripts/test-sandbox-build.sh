#!/bin/sh
# Sandbox/boundary image-build invariants for hanzoai/os.
#
# Step 1 of the native Bot architecture: this repo owns the BUILD copied
# from hanzoai/bot @ 8aaa88fa57533b3d86749cc3d84b0e140ceb92fc. Nothing here
# switches a consumer or publishes an image, so this gate checks only the
# facts that have to hold before digest parity can be attempted:
#
#   * every COPY/ADD source (outside --from=<stage>) exists in the context;
#   * every image in hanzo.yml names a Dockerfile that exists;
#   * docker/sandbox.version, the `version:` source hanzoai/ci derives
#     published tags from, is valid semver;
#   * the hanzo.yml image names, repos, tag-suffixes, platforms and STAGE
#     args are exactly the migrated list (sandbox-exec/dev/desktop/browser/
#     android/admin on ghcr.io/hanzoai/sandbox, boundary on
#     ghcr.io/hanzoai/boundary) - consumers name these by digest and tag,
#     so a renamed entry here is a breaking change, not a tidy-up;
#   * each build ends at final, with unique stage names and valid COPY sources;
#   * a connected Buildx builder or an installed hadolint also checks both recipes.
#
# POSIX sh, no dependencies beyond awk/grep-class coreutils. Usage:
#   sh scripts/test-sandbox-build.sh [repo-root]
set -u

failures=0
tmpfile=$(mktemp "${TMPDIR:-/tmp}/test-sandbox-build.XXXXXX") || exit 1
trap 'rm -f "$tmpfile"' EXIT HUP INT TERM

fail() {
  echo "FAIL: $*" >&2
  failures=$((failures + 1))
}

if [ "$#" -ge 1 ]; then
  root=$1
else
  script_dir=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
  root=$(CDPATH= cd -- "$script_dir/.." && pwd)
fi

echo "== sandbox image build checks =="
echo "root: $root"

# --- hanzo.yml exists, and every image in it names an existing dockerfile --
hanzo_yml=$root/hanzo.yml
if [ ! -f "$hanzo_yml" ]; then
  fail "hanzo.yml not found at $hanzo_yml"
  echo "FAILED: $failures check(s) failed" >&2
  exit 1
fi

# Distinct `dockerfile:` values from hanzo.yml, in first-seen order.
awk '
  /^[ \t]*dockerfile:[ \t]*/ {
    line = $0
    sub(/^[ \t]*dockerfile:[ \t]*/, "", line)
    sub(/[ \t]+#.*$/, "", line)
    gsub(/["'\''"]/, "", line)
    sub(/[ \t]+$/, "", line)
    if (line != "" && !seen[line]++) print line
  }
' "$hanzo_yml" > "$tmpfile"

dockerfiles=""
while IFS= read -r df; do
  [ -n "$df" ] || continue
  dockerfiles="$dockerfiles $df"
  if [ -f "$root/$df" ]; then
    echo "ok: hanzo.yml dockerfile exists: $df"
  else
    fail "hanzo.yml names dockerfile '$df' but $root/$df does not exist"
  fi
done < "$tmpfile"

# Trim the leading space; also require the two migrated Dockerfiles.
dockerfiles=$(printf '%s' "$dockerfiles" | sed 's/^ //')
if [ -z "$dockerfiles" ]; then
  fail "hanzo.yml names no dockerfile"
fi
for expected in Dockerfile.sandbox Dockerfile.boundary; do
  case " $dockerfiles " in
    *" $expected "*) ;;
    *) fail "hanzo.yml does not build $expected (expected both migrated Dockerfiles)" ;;
  esac
done

# --- hanzo.yml image names and tags are exactly the migrated list -----------
# Names/repo/tag-suffix/platforms in `images:` order, TAB-separated, one
# record per entry. Tag-suffix is "(none)" for boundary, which has none.
awk '
  /^[ \t]*-[ \t]*name:/ {
    if (have) print name "\t" repo "\t" suffix "\t" plats "\t" stage
    have = 1; name = ""; repo = ""; suffix = "(none)"; plats = ""; stage = ""
    line = $0; sub(/^[ \t]*-[ \t]*name:[ \t]*/, "", line)
    gsub(/["'\''"]/, "", line); sub(/[ \t]+#.*$/, "", line); sub(/[ \t]+$/, "", line)
    name = line
    next
  }
  have && /^[ \t]*repo:/ {
    line = $0; sub(/^[ \t]*repo:[ \t]*/, "", line)
    gsub(/["'\''"]/, "", line); sub(/[ \t]+#.*$/, "", line); sub(/[ \t]+$/, "", line)
    repo = line
    next
  }
  have && /^[ \t]*tag-suffix:/ {
    line = $0; sub(/^[ \t]*tag-suffix:[ \t]*/, "", line)
    gsub(/["'\''"]/, "", line); sub(/[ \t]+#.*$/, "", line); sub(/[ \t]+$/, "", line)
    suffix = line
    next
  }
  have && /^[ \t]*platforms:/ {
    line = $0; sub(/^[ \t]*platforms:[ \t]*/, "", line)
    gsub(/[][]/, "", line); gsub(/["'\''"]/, "", line)
    sub(/^[ \t]+/, "", line); sub(/[ \t]+$/, "", line)
    gsub(/[ \t]*,[ \t]*/, ",", line)
    plats = line
    next
  }
  have && /^[ \t]*args:/ {
    line = $0
    if (match(line, /STAGE:[ \t]*[A-Za-z0-9_.-]+/)) {
      stage = substr(line, RSTART, RLENGTH)
      sub(/^STAGE:[ \t]*/, "", stage)
    }
    next
  }
  have && /^test:/ { print name "\t" repo "\t" suffix "\t" plats "\t" stage; have = 0; exit }
  END { if (have) print name "\t" repo "\t" suffix "\t" plats "\t" stage }
' "$hanzo_yml" > "$tmpfile.images"

expected_images='sandbox-exec ghcr.io/hanzoai/sandbox exec linux/amd64,linux/arm64 exec
sandbox-dev ghcr.io/hanzoai/sandbox dev linux/amd64,linux/arm64 dev
sandbox-desktop ghcr.io/hanzoai/sandbox desktop linux/amd64,linux/arm64 desktop
sandbox-browser ghcr.io/hanzoai/sandbox browser linux/amd64,linux/arm64 browser
sandbox-android ghcr.io/hanzoai/sandbox android linux/amd64 android
sandbox-admin ghcr.io/hanzoai/sandbox admin linux/amd64,linux/arm64 admin
boundary ghcr.io/hanzoai/boundary (none) linux/amd64,linux/arm64 '
# Squeeze whitespace out of every record, drop blanks, sort: name/repo/
# tag-suffix/platforms/STAGE tuples compared as a set, in any file order.
canonical_images() {
  printf '%s\n' "$1" | sed 's/[ \t]//g; /^$/d' | LC_ALL=C sort | paste -sd';' -
}
actual_images=$(tr '\t' ' ' < "$tmpfile.images")
if [ "$(canonical_images "$actual_images")" = "$(canonical_images "$expected_images")" ]; then
  echo "ok: hanzo.yml images match the migrated list (name repo tag-suffix platforms STAGE):"
  tr '\t' ' ' < "$tmpfile.images" | while IFS= read -r rec; do echo "ok:   $rec"; done
else
  fail "hanzo.yml images differ from the migrated list"
  echo "  expected:" >&2
  printf '%s\n' "$expected_images" | sed 's/^/    /' >&2
  echo "  actual:" >&2
  tr '\t' ' ' < "$tmpfile.images" | sed 's/^/    /' >&2
fi
rm -f "$tmpfile.images"

# --- every COPY/ADD source exists ------------------------------------------
# Print context-relative sources and validate the local stage graph. These
# recipes name their stages and only COPY from earlier stages.
# Handles line continuations, --flag tokens, and the JSON-array form.
copy_sources() {
  awk '
    function handle(buf,   b, n, i, t, count, has_from, parts, np) {
      b = buf
      sub(/^[ \t]+/, "", b)
      if (b ~ /^FROM[ \t]/) {
        n = split(b, parts, /[ \t]+/)
        if (n != 4 || parts[3] != "AS" || parts[4] in stages) {
          print "invalid or duplicate stage: " b > "/dev/stderr"
          exit 1
        }
        last = parts[4]
        stages[last] = 1
        return
      }
      if (b !~ /^(COPY|ADD)([ \t]|$)/) return
      sub(/^(COPY|ADD)[ \t]+/, "", b)
      if (substr(b, 1, 1) == "[") {
        np = split(b, parts, /"/)
        count = 0
        for (i = 2; i <= np; i += 2) {
          if (parts[i] != "") { count++; vals[count] = parts[i] }
        }
        if (count < 2) return
        for (i = 1; i < count; i++) print vals[i]
        return
      }
      n = split(b, toks, /[ \t]+/)
      count = 0; has_from = 0; delete vals
      for (i = 1; i <= n; i++) {
        t = toks[i]
        if (t == "") continue
        if (t ~ /^--from(=|$)/) {
          from = (t == "--from" ? toks[++i] : substr(t, 8))
          if (!(from in stages) || from == last) {
            print "invalid COPY stage: " from > "/dev/stderr"
            exit 1
          }
          has_from = 1
          break
        }
        if (t ~ /^--/) continue
        count++; vals[count] = t
      }
      if (has_from || count < 2) return
      for (i = 1; i < count; i++) print vals[i]
    }
    {
      line = $0
      sub(/\r$/, "", line)
      buf = buf line
      if (line ~ /\\[ \t]*$/) {
        sub(/\\[ \t]*$/, "", buf)
        buf = buf " "
        next
      }
      handle(buf)
      buf = ""
    }
    END {
      if (buf != "") handle(buf)
      if (last != "final") exit 1
    }
  ' "$1"
}

for df in $dockerfiles; do
  [ -f "$root/$df" ] || continue
  if ! copy_sources "$root/$df" > "$tmpfile"; then
    fail "$df must use unique named stages, copy from earlier stages and end at final"
    continue
  fi
  echo "ok: $df build stages"
  while IFS= read -r src; do
    [ -n "$src" ] || continue
    case "$src" in
      http://*|https://*|git@*) continue ;;
    esac
    case "$src" in
      ./*) src=${src#./} ;;
    esac
    # Unquoted $src on purpose: pathname expansion must resolve globs
    # against the build context, exactly as the builder does.
    missing=$(
      CDPATH= cd -- "$root" 2>/dev/null || exit 1
      # shellcheck disable=SC2086
      for p in $src; do
        [ -e "$p" ] || printf '%s\n' "$p"
      done
    )
    if [ -n "$missing" ]; then
      for p in $missing; do
        fail "$df COPY source '$src' does not exist in the build context (missing: $p)"
      done
    else
      echo "ok: $df COPY source exists: $src"
    fi
  done < "$tmpfile"
done

# --- docker/sandbox.version is valid semver --------------------------------
version_file=$root/docker/sandbox.version
if [ ! -f "$version_file" ]; then
  fail "docker/sandbox.version not found (the version: source in hanzo.yml)"
else
  version=$(tr -d ' \t\r\n' < "$version_file")
  if awk -v v="$version" '
    BEGIN {
      np = split(v, a, "\\+")
      if (np > 2) exit 1
      if (np == 2) {
        if (a[2] == "") exit 1
        nb = split(a[2], b, "\\.")
        for (i = 1; i <= nb; i++) if (b[i] !~ /^[0-9A-Za-z-]+$/) exit 1
      }
      core = a[1]
      ip = index(core, "-")
      pre = ""
      if (ip > 0) {
        pre = substr(core, ip + 1)
        core = substr(core, 1, ip - 1)
        if (pre == "") exit 1
      }
      if (pre != "") {
        npr = split(pre, p, "\\.")
        for (i = 1; i <= npr; i++) {
          if (p[i] == "") exit 1
          if (p[i] ~ /^[0-9]+$/) {
            if (length(p[i]) > 1 && substr(p[i], 1, 1) == "0") exit 1
          } else if (p[i] !~ /^[0-9A-Za-z-]+$/) exit 1
        }
      }
      nc = split(core, c, "\\.")
      if (nc != 3) exit 1
      for (i = 1; i <= 3; i++) {
        if (c[i] !~ /^[0-9]+$/) exit 1
        if (length(c[i]) > 1 && substr(c[i], 1, 1) == "0") exit 1
      }
      exit 0
    }
  '; then
    echo "ok: docker/sandbox.version is valid semver: $version"
  else
    fail "docker/sandbox.version is not valid semver: '$version'"
  fi
fi

# --- docker buildx build --check, or hadolint ------------------------------
# A native VM may include the Docker CLI without a daemon. A named remote
# builder can still work. Once selected, any failure of --check is fatal.
if command -v docker >/dev/null 2>&1 && docker buildx version >/dev/null 2>&1 &&
    { [ -n "${BUILDX_BUILDER:-}" ] || docker info >/dev/null 2>&1; }; then
  for df in $dockerfiles; do
    [ -f "$root/$df" ] || continue
    echo "==> docker buildx build --check -f $df ."
    if (CDPATH= cd -- "$root" && docker buildx build --check -f "$df" .); then
      echo "ok: docker buildx build --check passes: $df"
    else
      fail "docker buildx build --check failed: $df"
    fi
  done
elif command -v hadolint >/dev/null 2>&1; then
  for df in $dockerfiles; do
    [ -f "$root/$df" ] || continue
    echo "==> hadolint $df"
    if (CDPATH= cd -- "$root" && hadolint "$df"); then
      echo "ok: hadolint passes: $df"
    else
      fail "hadolint failed: $df"
    fi
  done
else
  echo "note: no connected Buildx builder or hadolint. External lint SKIPPED. Local stage and source checks ran."
fi

if [ "$failures" -ne 0 ]; then
  echo "FAILED: $failures check(s) failed" >&2
  exit 1
fi
echo "PASS: all sandbox build checks passed"
