#!/usr/bin/env bash
set -euo pipefail

PROJECT=.
TEMPLATES="$(cd "$(dirname "$0")/.." && pwd)/templates"
HOOK_SYNC="$(cd "$(dirname "$0")" && pwd)/hook-sync.pl"
SYNC_HOOKS_ONLY=0
PROJECT_NAME=
PURPOSE=
TRACKS=
INITIAL_VERSION=0.1.0
TODOING=enabled
OPEN_SPEC=enabled
COMPONENT_OVERRIDES=0
CONTEXT_OVERRIDES=()

usage() {
  echo "usage: install.sh [--project DIR] [--templates DIR] [--project-name NAME] [--purpose TEXT] [--tracks none|code|documentation|mixed] [--todoing enabled|disabled] [--openspec enabled|disabled] [--context-file ID=enabled|disabled ...] [--sync-hooks]" >&2
  echo "  --sync-hooks  run only the ZCode hook synchronization against an existing" >&2
  echo "                .manifest/settings.yaml (explicit sync command; no install)" >&2
  exit 2
}

while (($#)); do
  case "$1" in
    --project|--templates|--project-name|--purpose|--tracks|--initial-version|--todoing|--openspec|--context-file)
      (($# >= 2)) || usage
      case "$1" in
        --project) PROJECT=$2 ;;
        --templates) TEMPLATES=$2 ;;
        --project-name) PROJECT_NAME=$2 ;;
        --purpose) PURPOSE=$2 ;;
        --tracks) TRACKS=$2 ;;
        --initial-version) INITIAL_VERSION=$2 ;;
        --todoing) TODOING=$2; COMPONENT_OVERRIDES=1 ;;
        --openspec) OPEN_SPEC=$2; COMPONENT_OVERRIDES=1 ;;
        --context-file) CONTEXT_OVERRIDES+=("$2") ;;
      esac
      shift 2
      ;;
    --sync-hooks)
      SYNC_HOOKS_ONLY=1
      shift
      ;;
    *) usage ;;
  esac
done

[[ -d $PROJECT ]] || { echo "PROJECT_NOT_FOUND: $PROJECT" >&2; exit 1; }
PROJECT=$(cd "$PROJECT" && pwd)
MK=$PROJECT/.manifest

INSTALLED=()
SKIPPED=()
PENDING=()
CONFLICTS=()
SYNC_FAILED=0

CONTEXT_IDS=(agents llm-navigation versioning releases logging code-rules test-rules commit-rules version llmignore)
CONTEXT_FILES=(AGENTS.md llms.txt VERSIONING.md RELEASES.md LOG_RULES.md CODE_RULES.md TEST_RULES.md COMMIT_RULES.md VERSION .llmignore)
CONTEXT_TEMPLATES=(agents.template.md llm.template.txt versioning.template.md code-releases.template.md code-log-rules.template.md code-rules.template.md code-test-rules.template.md commit-rules.template.md version.template llmignore.template)
context_settings_present=0

sha256_of() {
  if command -v sha256sum >/dev/null 2>&1; then
    sha256sum "$1" | awk '{print $1}'
  elif command -v shasum >/dev/null 2>&1; then
    shasum -a 256 "$1" | awk '{print $1}'
  else
    return 1
  fi
}
fail() { echo "$1" >&2; exit 1; }

# Run the ZCode hook synchronizer against the project config and record the
# result in the report. The synchronizer is idempotent and fail-closed: on
# abort it writes nothing to the ZCode config and returns a non-zero status,
# so a failed sync never corrupts user data. No daemon or background process
# is started; ZCode applies changes on a new session or /reload.
sync_hooks() {
  local zcode_config="$PROJECT/.zcode/config.json"
  local out
  if out=$(perl "$HOOK_SYNC" "$CONFIG" "$zcode_config" 2>&1); then
    SYNC_FAILED=0
    INSTALLED+=(".zcode/config.json (hook sync: $out)")
    PENDING+=("ZCode hooks changed; start a new ZCode session or run /reload to apply")
  else
    SYNC_FAILED=1
    PENDING+=("hook sync aborted; ZCode config unchanged ($out)")
  fi
}

analyze_tracks() {
  local code=0 docs=0
  find "$PROJECT" -path "$PROJECT/.git" -prune -o -path "$PROJECT/.manifest" -prune -o -type f \( -name '*.c' -o -name '*.cpp' -o -name '*.cs' -o -name '*.go' -o -name '*.java' -o -name '*.js' -o -name '*.py' -o -name '*.rs' -o -name '*.sh' -o -name '*.ts' \) -print | grep -q . && code=1 || true
  [[ -d "$PROJECT/docs" ]] && docs=1
  if ((code && docs)); then echo mixed
  elif ((code)); then echo code
  elif ((docs)); then echo documentation
  else echo none
  fi
}

[[ -n $TRACKS ]] || TRACKS=$(analyze_tracks)
case "$TRACKS" in none|code|documentation|mixed) ;; *) fail "INVALID_TRACKS: $TRACKS" ;; esac
case "$TODOING:$OPEN_SPEC" in enabled:enabled|enabled:disabled|disabled:enabled|disabled:disabled) ;; *) fail INVALID_COMPONENT_SELECTION ;; esac

for override in "${CONTEXT_OVERRIDES[@]}"; do
  [[ $override == *=* ]] || fail "INVALID_CONTEXT_FILE_OVERRIDE: $override"
  id=${override%%=*}
  value=${override#*=}
  found=0
  for known in "${CONTEXT_IDS[@]}"; do
    [[ $known == "$id" ]] && found=1
  done
  ((found)) || fail "UNKNOWN_CONTEXT_FILE: $id"
  case "$value" in enabled|disabled) ;; *) fail "INVALID_CONTEXT_FILE_STATE: $override" ;; esac
done

[[ -n $PROJECT_NAME ]] || PROJECT_NAME=$(basename "$PROJECT")
[[ -n $PURPOSE ]] || PURPOSE="Not established."
[[ $PROJECT_NAME != *$'\n'* && $PROJECT_NAME != *$'\r'* ]] || fail INVALID_PROJECT_NAME
[[ -d $TEMPLATES && -r $TEMPLATES ]] || fail "TEMPLATES_UNAVAILABLE: $TEMPLATES"
command -v git >/dev/null 2>&1 || fail GIT_UNAVAILABLE
git -C "$PROJECT" rev-parse --is-inside-work-tree >/dev/null 2>&1 || fail NOT_A_GIT_WORKTREE
command -v perl >/dev/null 2>&1 && perl -e 'exit 0' >/dev/null 2>&1 || fail PERL_REQUIRED
sha256_of "$0" >/dev/null || fail SHA256_REQUIRED

probe=$(mktemp "$PROJECT/.manifest-write-probe.XXXXXX") || fail PROJECT_NOT_WRITABLE
rm -f "$probe"

CONFIG=$MK/settings.yaml
CHECKSUM=$MK/settings.yaml.sha256
LEGACY_CONFIG=$MK/manifest.yaml
LEGACY_CHECKSUM=$MK/manifest.yaml.checksum
config_exists=0
[[ ! -e $MK || -d $MK ]] || fail MANIFEST_PATH_CONFLICT
# Migrate only a valid legacy pair; ambiguous layouts are never guessed.
if [[ -e $LEGACY_CONFIG || -e $LEGACY_CHECKSUM ]]; then
  [[ ! -e $CONFIG && ! -e $CHECKSUM ]] || fail CONFIG_LAYOUT_CONFLICT
  [[ -f $LEGACY_CONFIG && -f $LEGACY_CHECKSUM ]] || fail LEGACY_CONFIG_INCOMPLETE
  legacy_expected=$(sed 's/^[^:]*://' "$LEGACY_CHECKSUM")
  legacy_actual=$(sha256_of "$LEGACY_CONFIG")
  [[ $legacy_actual == "$legacy_expected" ]] || fail CHECKSUM_MISMATCH
  grep -q '^format_version: 1
  tmp_checksum=$(mktemp "$MK/.settings-checksum.XXXXXX") || { rm -f "$tmp_config"; fail CONFIG_MIGRATION_STAGE_FAILED; }
  cp "$LEGACY_CONFIG" "$tmp_config" || { rm -f "$tmp_config" "$tmp_checksum"; fail CONFIG_MIGRATION_COPY_FAILED; }
  migrated_hash=$(sha256_of "$tmp_config")
  echo "sha256sum:$migrated_hash" >"$tmp_checksum"
  ln "$tmp_config" "$CONFIG" 2>/dev/null || { rm -f "$tmp_config" "$tmp_checksum"; fail CONFIG_MIGRATION_TARGET_CONFLICT; }
  ln "$tmp_checksum" "$CHECKSUM" 2>/dev/null || { rm -f "$tmp_config" "$tmp_checksum" "$CONFIG"; fail CONFIG_MIGRATION_TARGET_CONFLICT; }
  rm -f "$tmp_config" "$tmp_checksum"
  [[ $(sha256_of "$CONFIG") == "$migrated_hash" ]] || { rm -f "$CONFIG" "$CHECKSUM"; fail CONFIG_MIGRATION_VERIFY_FAILED; }
  rm -f "$LEGACY_CONFIG" "$LEGACY_CHECKSUM"
fi
if [[ -e $CONFIG ]]; then
  [[ -f $CONFIG ]] || fail CONFIG_PATH_CONFLICT
  config_exists=1
  ((COMPONENT_OVERRIDES == 0 && ${#CONTEXT_OVERRIDES[@]} == 0)) || fail "EXISTING_CONFIG_IMMUTABLE: setting overrides require an explicit configuration change"
  [[ -f $CHECKSUM ]] || fail "CHECKSUM_MISSING: refusing writes"
  expected=$(sed 's/^[^:]*://' "$CHECKSUM")
  actual=$(sha256_of "$CONFIG")
  [[ $actual == "$expected" ]] || fail "CHECKSUM_MISMATCH: $CONFIG"
  grep -q '^format_version: 1$' "$CONFIG" || fail "CONFIG_UNSUPPORTED: explicit migration required"
  for key in todoing openspec; do
    grep -A1 "^  $key:" "$CONFIG" | grep -Eq '^[[:space:]]+enabled: (true|false)$' || fail "CONFIG_INVALID: components.$key.enabled"
  done
  for key in workflow_preflight git_hooks git_checks openspec_validation tests review_gate additional_gates; do
    grep -A1 "^  $key:" "$CONFIG" | grep -Eq '^[[:space:]]+enabled: (true|false)$' || fail "CONFIG_INVALID: checks.$key.enabled"
  done
  if grep -q '^context_files:$' "$CONFIG"; then
    context_settings_present=1
    for key in "${CONTEXT_IDS[@]}"; do
      grep -A2 "^  $key:" "$CONFIG" | grep -Eq '^[[:space:]]+enabled: (true|false)$' || fail "CONFIG_INVALID: context_files.$key.enabled"
    done
  else
    PENDING+=("context_files settings absent in existing config; context installation skipped pending explicit migration")
  fi
elif [[ -e $CHECKSUM ]]; then
  fail CHECKSUM_ORPHANED
fi

# Explicit sync command: requires an existing, validated configuration and runs
# only the ZCode hook synchronization. It never creates or rewrites the
# Manifest configuration.
if ((SYNC_HOOKS_ONLY)); then
  ((config_exists)) || fail "SYNC_REQUIRES_EXISTING_CONFIG: no .manifest/settings.yaml; run init first"
  sync_hooks
  echo "== MANIFEST HOOK SYNC REPORT =="
  if ((SYNC_FAILED)); then
    # Sync aborted: report the failure and exit non-zero. Never print
    # "SYNC OK" when the synchronizer refused to write.
    echo "== PENDING (${#PENDING[@]})"; printf '  %s\n' "${PENDING[@]}"
    echo "SYNC FAILED"
    exit 1
  fi
  echo "== INSTALLED (${#INSTALLED[@]})"; printf '  %s\n' "${INSTALLED[@]}"
  echo "== PENDING (${#PENDING[@]})"; printf '  %s\n' "${PENDING[@]}"
  echo "SYNC OK"
  exit 0
fi

if (( ! config_exists )); then
  if [[ -t 0 ]]; then
    read -r -p "Project name [$PROJECT_NAME]: " answer; [[ -z $answer ]] || PROJECT_NAME=$answer
    read -r -p "Project purpose [$PURPOSE]: " answer; [[ -z $answer ]] || PURPOSE=$answer
    read -r -p "Tracks [$TRACKS]: " answer; [[ -z $answer ]] || TRACKS=$answer
    case "$TRACKS" in none|code|documentation|mixed) ;; *) fail "INVALID_TRACKS: $TRACKS" ;; esac
  fi

  mkdir -p "$MK"
  todoing_enabled=false
  openspec_enabled=false
  [[ $TODOING == enabled ]] && todoing_enabled=true
  [[ $OPEN_SPEC == enabled ]] && openspec_enabled=true
  yaml_name=$(printf '%s' "$PROJECT_NAME" | perl -pe 's/\\/\\\\/g; s/"/\\"/g; s/\r/\\r/g')
  tmp=$(mktemp "$MK/.settings.yaml.XXXXXX")
  {
    printf 'format_version: 1\nproject:\n  name: "%s"\n  tracks: %s\n  created: "%s"\n' "$yaml_name" "$TRACKS" "$(date +%F)"
    printf 'components:\n  todoing:\n    enabled: %s\n  openspec:\n    enabled: %s\ncontext_files:\n' "$todoing_enabled" "$openspec_enabled"
    for i in "${!CONTEXT_IDS[@]}"; do
      state=false
      for override in "${CONTEXT_OVERRIDES[@]}"; do
        [[ ${override%%=*} == "${CONTEXT_IDS[$i]}" ]] && state=${override#*=}
      done
      [[ $state == enabled ]] && state=true || state=false
      printf '  %s:\n    enabled: %s\n' "${CONTEXT_IDS[$i]}" "$state"
    done
    printf 'checks:\n'
    for key in workflow_preflight git_hooks git_checks openspec_validation tests review_gate additional_gates; do
      printf '  %s:\n    enabled: false\n' "$key"
    done
  } >"$tmp"
  ln "$tmp" "$CONFIG" 2>/dev/null || { rm -f "$tmp"; fail CONFIG_RACE; }
  rm -f "$tmp"

  hash=$(sha256_of "$CONFIG")
  tmp=$(mktemp "$MK/.settings-checksum.XXXXXX")
  printf 'sha256sum:%s\n' "$hash" >"$tmp"
  ln "$tmp" "$CHECKSUM" 2>/dev/null || { rm -f "$tmp"; fail CHECKSUM_RACE; }
  rm -f "$tmp"

  INSTALLED+=(".manifest/settings.yaml" ".manifest/settings.yaml.sha256")
  context_settings_present=1
else
  SKIPPED+=(".manifest/settings.yaml (preserved; checksum valid)")
fi

# Hook synchronization (FR 4.3): run as part of init/update when a `hooks:`
# section is present. A configuration without a `hooks:` section is left
# untouched; enabling hooks requires an explicit migration (see hook-migrate.pl).
if grep -q '^hooks:' "$CONFIG"; then
  sync_hooks
else
  PENDING+=("hooks section absent; explicit migration required to enable hooks")
fi

tmpdir=$(mktemp -d "$PROJECT/.manifest-stage.XXXXXX") || fail STAGING_FAILED
trap 'rm -rf "$tmpdir"' EXIT

if ((context_settings_present)); then
  for i in "${!CONTEXT_IDS[@]}"; do
    id=${CONTEXT_IDS[$i]}
    state=$(grep -A2 "^  $id:" "$CONFIG" | sed -n 's/^[[:space:]]*enabled: //p')
    [[ $state == true ]] || continue

    name=${CONTEXT_FILES[$i]}
    src=$TEMPLATES/${CONTEXT_TEMPLATES[$i]}
    [[ -f $src ]] || fail "TEMPLATE_MISSING: $src"

    if [[ -e $PROJECT/$name || -L $PROJECT/$name ]]; then
      if [[ -f $PROJECT/$name || -L $PROJECT/$name ]]; then
        SKIPPED+=("$name (already exists; preserved)")
      else
        CONFLICTS+=("$name (path exists but is not a regular file)")
      fi
      continue
    fi

    rendered=$tmpdir/$name
    PROJECT_NAME="$PROJECT_NAME" PURPOSE="$PURPOSE" INITIAL_VERSION="$INITIAL_VERSION" perl -pe '
      s/\{%\s*if\s+\w+\s*%\}(.*?)\{%\s*else\s*%\}(.*?)\{%\s*endif\s*%\}/$2/gs;
      s/\{%\s*if\s+\w+\s*%\}.*?\{%\s*endif\s*%\}//gs;
      s/\{\{PROJECT_NAME\}\}/$ENV{PROJECT_NAME}/g;
      s/\{\{PROJECT_PURPOSE\}\}/$ENV{PURPOSE}/g;
      s/\{\{INITIAL_VERSION\}\}/$ENV{INITIAL_VERSION}/g;
      s/\{\{[A-Z0-9_]+\}\}//g;
    ' "$src" >"$rendered"
    chmod 644 "$rendered"
    grep -q -e '{{' -e '{%' "$rendered" && fail "TEMPLATE_RENDER_FAILED: $name"

    if ln "$rendered" "$PROJECT/$name" 2>/dev/null; then
      INSTALLED+=("$name")
    else
      SKIPPED+=("$name (appeared during install; preserved)")
    fi
  done
fi

if [[ -L $PROJECT/.gitignore ]]; then
  CONFLICTS+=(".gitignore (symbolic link; preserved)")
elif [[ -e $PROJECT/.gitignore && ! -f $PROJECT/.gitignore ]]; then
  CONFLICTS+=(".gitignore (path is not a regular file)")
elif [[ -f $PROJECT/.gitignore ]]; then
  if ! grep -Eq '^[[:space:]]*temp/([[:space:]]|$)' "$PROJECT/.gitignore"; then
    printf '\n# Manifest temporary workspace\ntemp/\n' >>"$PROJECT/.gitignore"
    INSTALLED+=(".gitignore (added temp/ exclusion)")
  else
    SKIPPED+=(".gitignore temp/ exclusion already present")
  fi
else
  printf '# Manifest temporary workspace\ntemp/\n' >"$PROJECT/.gitignore"
  INSTALLED+=(".gitignore")
fi

if grep -A1 '^  openspec:' "$CONFIG" | grep -q 'enabled: true'; then
  if [[ -L $PROJECT/openspec || ( -e $PROJECT/openspec && ! -d $PROJECT/openspec ) ]]; then
    CONFLICTS+=("openspec (path is not a real directory)")
  else
    mkdir -p "$PROJECT/openspec/specs" "$PROJECT/openspec/changes"
    if [[ ! -e $PROJECT/openspec/config.yaml ]]; then
      [[ -f $TEMPLATES/openspec-config.yaml ]] || fail OPENSPEC_TEMPLATE_MISSING
      cp "$TEMPLATES/openspec-config.yaml" "$tmpdir/openspec-config.yaml"
      chmod 644 "$tmpdir/openspec-config.yaml"
      if ln "$tmpdir/openspec-config.yaml" "$PROJECT/openspec/config.yaml" 2>/dev/null; then
        INSTALLED+=("openspec/config.yaml")
      else
        SKIPPED+=("openspec/config.yaml (appeared during install; preserved)")
      fi
    elif [[ -f $PROJECT/openspec/config.yaml || -L $PROJECT/openspec/config.yaml ]]; then
      SKIPPED+=("openspec/config.yaml (already exists; preserved)")
    else
      CONFLICTS+=("openspec/config.yaml (path exists but is not a regular file)")
    fi
  fi
fi

if grep -A1 '^  todoing:' "$CONFIG" | grep -q 'enabled: true'; then
  if command -v todoing >/dev/null 2>&1; then
    PENDING+=("Todoing binary detected; run documented non-destructive store bootstrap")
  else
    PENDING+=("Todoing enabled; user must install its binary before Todoing workflow use")
  fi
fi

if [[ -n $(git -C "$PROJECT" ls-files -- temp/) ]]; then
  PENDING+=("temp/ contains Git-tracked files; installer did not untrack or delete them")
fi

echo "== MANIFEST CONNECTION REPORT =="
echo "== INSTALLED (${#INSTALLED[@]})"; printf '  %s\n' "${INSTALLED[@]}"
echo "== PRESERVED (${#SKIPPED[@]})"; printf '  %s\n' "${SKIPPED[@]}"
echo "== PENDING (${#PENDING[@]})"; printf '  %s\n' "${PENDING[@]}"
echo "== CONFLICTS (${#CONFLICTS[@]})"; printf '  %s\n' "${CONFLICTS[@]}"
if (( ${#CONFLICTS[@]} > 0 )); then exit 3; fi
if ((SYNC_FAILED)); then
  # The Manifest configuration was written, but the ZCode hook synchronization
  # was aborted (fail-closed; the ZCode config is unchanged). Report the
  # failure and exit non-zero so the caller knows the install did not fully
  # succeed. The user can retry with an explicit --sync-hooks.
  echo "INIT FAILED (hook sync aborted; ZCode config unchanged)"
  exit 1
fi
echo "INIT OK"
 "$LEGACY_CONFIG" || fail CONFIG_UNSUPPORTED
  # Validate the legacy schema before removing its only original copy.
  for key in todoing openspec; do
    grep -A1 "^  $key:" "$LEGACY_CONFIG" | grep -Eq '^[[:space:]]+enabled: (true|false)
  tmp_checksum=$(mktemp "$MK/.settings-checksum.XXXXXX") || { rm -f "$tmp_config"; fail CONFIG_MIGRATION_STAGE_FAILED; }
  cp "$LEGACY_CONFIG" "$tmp_config" || { rm -f "$tmp_config" "$tmp_checksum"; fail CONFIG_MIGRATION_COPY_FAILED; }
  migrated_hash=$(sha256_of "$tmp_config")
  echo "sha256sum:$migrated_hash" >"$tmp_checksum"
  ln "$tmp_config" "$CONFIG" 2>/dev/null || { rm -f "$tmp_config" "$tmp_checksum"; fail CONFIG_MIGRATION_TARGET_CONFLICT; }
  ln "$tmp_checksum" "$CHECKSUM" 2>/dev/null || { rm -f "$tmp_config" "$tmp_checksum" "$CONFIG"; fail CONFIG_MIGRATION_TARGET_CONFLICT; }
  rm -f "$tmp_config" "$tmp_checksum"
  [[ $(sha256_of "$CONFIG") == "$migrated_hash" ]] || { rm -f "$CONFIG" "$CHECKSUM"; fail CONFIG_MIGRATION_VERIFY_FAILED; }
  rm -f "$LEGACY_CONFIG" "$LEGACY_CHECKSUM"
fi
if [[ -e $CONFIG ]]; then
  [[ -f $CONFIG ]] || fail CONFIG_PATH_CONFLICT
  config_exists=1
  ((COMPONENT_OVERRIDES == 0 && ${#CONTEXT_OVERRIDES[@]} == 0)) || fail "EXISTING_CONFIG_IMMUTABLE: setting overrides require an explicit configuration change"
  [[ -f $CHECKSUM ]] || fail "CHECKSUM_MISSING: refusing writes"
  expected=$(sed 's/^[^:]*://' "$CHECKSUM")
  actual=$(sha256_of "$CONFIG")
  [[ $actual == "$expected" ]] || fail "CHECKSUM_MISMATCH: $CONFIG"
  grep -q '^format_version: 1$' "$CONFIG" || fail "CONFIG_UNSUPPORTED: explicit migration required"
  for key in todoing openspec; do
    grep -A1 "^  $key:" "$CONFIG" | grep -Eq '^[[:space:]]+enabled: (true|false)$' || fail "CONFIG_INVALID: components.$key.enabled"
  done
  for key in workflow_preflight git_hooks git_checks openspec_validation tests review_gate additional_gates; do
    grep -A1 "^  $key:" "$CONFIG" | grep -Eq '^[[:space:]]+enabled: (true|false)$' || fail "CONFIG_INVALID: checks.$key.enabled"
  done
  if grep -q '^context_files:$' "$CONFIG"; then
    context_settings_present=1
    for key in "${CONTEXT_IDS[@]}"; do
      grep -A2 "^  $key:" "$CONFIG" | grep -Eq '^[[:space:]]+enabled: (true|false)$' || fail "CONFIG_INVALID: context_files.$key.enabled"
    done
  else
    PENDING+=("context_files settings absent in existing config; context installation skipped pending explicit migration")
  fi
elif [[ -e $CHECKSUM ]]; then
  fail CHECKSUM_ORPHANED
fi

# Explicit sync command: requires an existing, validated configuration and runs
# only the ZCode hook synchronization. It never creates or rewrites the
# Manifest configuration.
if ((SYNC_HOOKS_ONLY)); then
  ((config_exists)) || fail "SYNC_REQUIRES_EXISTING_CONFIG: no .manifest/settings.yaml; run init first"
  sync_hooks
  echo "== MANIFEST HOOK SYNC REPORT =="
  if ((SYNC_FAILED)); then
    # Sync aborted: report the failure and exit non-zero. Never print
    # "SYNC OK" when the synchronizer refused to write.
    echo "== PENDING (${#PENDING[@]})"; printf '  %s\n' "${PENDING[@]}"
    echo "SYNC FAILED"
    exit 1
  fi
  echo "== INSTALLED (${#INSTALLED[@]})"; printf '  %s\n' "${INSTALLED[@]}"
  echo "== PENDING (${#PENDING[@]})"; printf '  %s\n' "${PENDING[@]}"
  echo "SYNC OK"
  exit 0
fi

if (( ! config_exists )); then
  if [[ -t 0 ]]; then
    read -r -p "Project name [$PROJECT_NAME]: " answer; [[ -z $answer ]] || PROJECT_NAME=$answer
    read -r -p "Project purpose [$PURPOSE]: " answer; [[ -z $answer ]] || PURPOSE=$answer
    read -r -p "Tracks [$TRACKS]: " answer; [[ -z $answer ]] || TRACKS=$answer
    case "$TRACKS" in none|code|documentation|mixed) ;; *) fail "INVALID_TRACKS: $TRACKS" ;; esac
  fi

  mkdir -p "$MK"
  todoing_enabled=false
  openspec_enabled=false
  [[ $TODOING == enabled ]] && todoing_enabled=true
  [[ $OPEN_SPEC == enabled ]] && openspec_enabled=true
  yaml_name=$(printf '%s' "$PROJECT_NAME" | perl -pe 's/\\/\\\\/g; s/"/\\"/g; s/\r/\\r/g')
  tmp=$(mktemp "$MK/.settings.yaml.XXXXXX")
  {
    printf 'format_version: 1\nproject:\n  name: "%s"\n  tracks: %s\n  created: "%s"\n' "$yaml_name" "$TRACKS" "$(date +%F)"
    printf 'components:\n  todoing:\n    enabled: %s\n  openspec:\n    enabled: %s\ncontext_files:\n' "$todoing_enabled" "$openspec_enabled"
    for i in "${!CONTEXT_IDS[@]}"; do
      state=false
      for override in "${CONTEXT_OVERRIDES[@]}"; do
        [[ ${override%%=*} == "${CONTEXT_IDS[$i]}" ]] && state=${override#*=}
      done
      [[ $state == enabled ]] && state=true || state=false
      printf '  %s:\n    enabled: %s\n' "${CONTEXT_IDS[$i]}" "$state"
    done
    printf 'checks:\n'
    for key in workflow_preflight git_hooks git_checks openspec_validation tests review_gate additional_gates; do
      printf '  %s:\n    enabled: false\n' "$key"
    done
  } >"$tmp"
  ln "$tmp" "$CONFIG" 2>/dev/null || { rm -f "$tmp"; fail CONFIG_RACE; }
  rm -f "$tmp"

  hash=$(sha256_of "$CONFIG")
  tmp=$(mktemp "$MK/.settings-checksum.XXXXXX")
  printf 'sha256sum:%s\n' "$hash" >"$tmp"
  ln "$tmp" "$CHECKSUM" 2>/dev/null || { rm -f "$tmp"; fail CHECKSUM_RACE; }
  rm -f "$tmp"

  INSTALLED+=(".manifest/settings.yaml" ".manifest/settings.yaml.sha256")
  context_settings_present=1
else
  SKIPPED+=(".manifest/settings.yaml (preserved; checksum valid)")
fi

# Hook synchronization (FR 4.3): run as part of init/update when a `hooks:`
# section is present. A configuration without a `hooks:` section is left
# untouched; enabling hooks requires an explicit migration (see hook-migrate.pl).
if grep -q '^hooks:' "$CONFIG"; then
  sync_hooks
else
  PENDING+=("hooks section absent; explicit migration required to enable hooks")
fi

tmpdir=$(mktemp -d "$PROJECT/.manifest-stage.XXXXXX") || fail STAGING_FAILED
trap 'rm -rf "$tmpdir"' EXIT

if ((context_settings_present)); then
  for i in "${!CONTEXT_IDS[@]}"; do
    id=${CONTEXT_IDS[$i]}
    state=$(grep -A2 "^  $id:" "$CONFIG" | sed -n 's/^[[:space:]]*enabled: //p')
    [[ $state == true ]] || continue

    name=${CONTEXT_FILES[$i]}
    src=$TEMPLATES/${CONTEXT_TEMPLATES[$i]}
    [[ -f $src ]] || fail "TEMPLATE_MISSING: $src"

    if [[ -e $PROJECT/$name || -L $PROJECT/$name ]]; then
      if [[ -f $PROJECT/$name || -L $PROJECT/$name ]]; then
        SKIPPED+=("$name (already exists; preserved)")
      else
        CONFLICTS+=("$name (path exists but is not a regular file)")
      fi
      continue
    fi

    rendered=$tmpdir/$name
    PROJECT_NAME="$PROJECT_NAME" PURPOSE="$PURPOSE" INITIAL_VERSION="$INITIAL_VERSION" perl -pe '
      s/\{%\s*if\s+\w+\s*%\}(.*?)\{%\s*else\s*%\}(.*?)\{%\s*endif\s*%\}/$2/gs;
      s/\{%\s*if\s+\w+\s*%\}.*?\{%\s*endif\s*%\}//gs;
      s/\{\{PROJECT_NAME\}\}/$ENV{PROJECT_NAME}/g;
      s/\{\{PROJECT_PURPOSE\}\}/$ENV{PURPOSE}/g;
      s/\{\{INITIAL_VERSION\}\}/$ENV{INITIAL_VERSION}/g;
      s/\{\{[A-Z0-9_]+\}\}//g;
    ' "$src" >"$rendered"
    chmod 644 "$rendered"
    grep -q -e '{{' -e '{%' "$rendered" && fail "TEMPLATE_RENDER_FAILED: $name"

    if ln "$rendered" "$PROJECT/$name" 2>/dev/null; then
      INSTALLED+=("$name")
    else
      SKIPPED+=("$name (appeared during install; preserved)")
    fi
  done
fi

if [[ -L $PROJECT/.gitignore ]]; then
  CONFLICTS+=(".gitignore (symbolic link; preserved)")
elif [[ -e $PROJECT/.gitignore && ! -f $PROJECT/.gitignore ]]; then
  CONFLICTS+=(".gitignore (path is not a regular file)")
elif [[ -f $PROJECT/.gitignore ]]; then
  if ! grep -Eq '^[[:space:]]*temp/([[:space:]]|$)' "$PROJECT/.gitignore"; then
    printf '\n# Manifest temporary workspace\ntemp/\n' >>"$PROJECT/.gitignore"
    INSTALLED+=(".gitignore (added temp/ exclusion)")
  else
    SKIPPED+=(".gitignore temp/ exclusion already present")
  fi
else
  printf '# Manifest temporary workspace\ntemp/\n' >"$PROJECT/.gitignore"
  INSTALLED+=(".gitignore")
fi

if grep -A1 '^  openspec:' "$CONFIG" | grep -q 'enabled: true'; then
  if [[ -L $PROJECT/openspec || ( -e $PROJECT/openspec && ! -d $PROJECT/openspec ) ]]; then
    CONFLICTS+=("openspec (path is not a real directory)")
  else
    mkdir -p "$PROJECT/openspec/specs" "$PROJECT/openspec/changes"
    if [[ ! -e $PROJECT/openspec/config.yaml ]]; then
      [[ -f $TEMPLATES/openspec-config.yaml ]] || fail OPENSPEC_TEMPLATE_MISSING
      cp "$TEMPLATES/openspec-config.yaml" "$tmpdir/openspec-config.yaml"
      chmod 644 "$tmpdir/openspec-config.yaml"
      if ln "$tmpdir/openspec-config.yaml" "$PROJECT/openspec/config.yaml" 2>/dev/null; then
        INSTALLED+=("openspec/config.yaml")
      else
        SKIPPED+=("openspec/config.yaml (appeared during install; preserved)")
      fi
    elif [[ -f $PROJECT/openspec/config.yaml || -L $PROJECT/openspec/config.yaml ]]; then
      SKIPPED+=("openspec/config.yaml (already exists; preserved)")
    else
      CONFLICTS+=("openspec/config.yaml (path exists but is not a regular file)")
    fi
  fi
fi

if grep -A1 '^  todoing:' "$CONFIG" | grep -q 'enabled: true'; then
  if command -v todoing >/dev/null 2>&1; then
    PENDING+=("Todoing binary detected; run documented non-destructive store bootstrap")
  else
    PENDING+=("Todoing enabled; user must install its binary before Todoing workflow use")
  fi
fi

if [[ -n $(git -C "$PROJECT" ls-files -- temp/) ]]; then
  PENDING+=("temp/ contains Git-tracked files; installer did not untrack or delete them")
fi

echo "== MANIFEST CONNECTION REPORT =="
echo "== INSTALLED (${#INSTALLED[@]})"; printf '  %s\n' "${INSTALLED[@]}"
echo "== PRESERVED (${#SKIPPED[@]})"; printf '  %s\n' "${SKIPPED[@]}"
echo "== PENDING (${#PENDING[@]})"; printf '  %s\n' "${PENDING[@]}"
echo "== CONFLICTS (${#CONFLICTS[@]})"; printf '  %s\n' "${CONFLICTS[@]}"
if (( ${#CONFLICTS[@]} > 0 )); then exit 3; fi
if ((SYNC_FAILED)); then
  # The Manifest configuration was written, but the ZCode hook synchronization
  # was aborted (fail-closed; the ZCode config is unchanged). Report the
  # failure and exit non-zero so the caller knows the install did not fully
  # succeed. The user can retry with an explicit --sync-hooks.
  echo "INIT FAILED (hook sync aborted; ZCode config unchanged)"
  exit 1
fi
echo "INIT OK"
 || fail "CONFIG_INVALID: components.$key.enabled"
  done
  for key in workflow_preflight git_hooks git_checks openspec_validation tests review_gate additional_gates; do
    grep -A1 "^  $key:" "$LEGACY_CONFIG" | grep -Eq '^[[:space:]]+enabled: (true|false)
  tmp_checksum=$(mktemp "$MK/.settings-checksum.XXXXXX") || { rm -f "$tmp_config"; fail CONFIG_MIGRATION_STAGE_FAILED; }
  cp "$LEGACY_CONFIG" "$tmp_config" || { rm -f "$tmp_config" "$tmp_checksum"; fail CONFIG_MIGRATION_COPY_FAILED; }
  migrated_hash=$(sha256_of "$tmp_config")
  echo "sha256sum:$migrated_hash" >"$tmp_checksum"
  ln "$tmp_config" "$CONFIG" 2>/dev/null || { rm -f "$tmp_config" "$tmp_checksum"; fail CONFIG_MIGRATION_TARGET_CONFLICT; }
  ln "$tmp_checksum" "$CHECKSUM" 2>/dev/null || { rm -f "$tmp_config" "$tmp_checksum" "$CONFIG"; fail CONFIG_MIGRATION_TARGET_CONFLICT; }
  rm -f "$tmp_config" "$tmp_checksum"
  [[ $(sha256_of "$CONFIG") == "$migrated_hash" ]] || { rm -f "$CONFIG" "$CHECKSUM"; fail CONFIG_MIGRATION_VERIFY_FAILED; }
  rm -f "$LEGACY_CONFIG" "$LEGACY_CHECKSUM"
fi
if [[ -e $CONFIG ]]; then
  [[ -f $CONFIG ]] || fail CONFIG_PATH_CONFLICT
  config_exists=1
  ((COMPONENT_OVERRIDES == 0 && ${#CONTEXT_OVERRIDES[@]} == 0)) || fail "EXISTING_CONFIG_IMMUTABLE: setting overrides require an explicit configuration change"
  [[ -f $CHECKSUM ]] || fail "CHECKSUM_MISSING: refusing writes"
  expected=$(sed 's/^[^:]*://' "$CHECKSUM")
  actual=$(sha256_of "$CONFIG")
  [[ $actual == "$expected" ]] || fail "CHECKSUM_MISMATCH: $CONFIG"
  grep -q '^format_version: 1$' "$CONFIG" || fail "CONFIG_UNSUPPORTED: explicit migration required"
  for key in todoing openspec; do
    grep -A1 "^  $key:" "$CONFIG" | grep -Eq '^[[:space:]]+enabled: (true|false)$' || fail "CONFIG_INVALID: components.$key.enabled"
  done
  for key in workflow_preflight git_hooks git_checks openspec_validation tests review_gate additional_gates; do
    grep -A1 "^  $key:" "$CONFIG" | grep -Eq '^[[:space:]]+enabled: (true|false)$' || fail "CONFIG_INVALID: checks.$key.enabled"
  done
  if grep -q '^context_files:$' "$CONFIG"; then
    context_settings_present=1
    for key in "${CONTEXT_IDS[@]}"; do
      grep -A2 "^  $key:" "$CONFIG" | grep -Eq '^[[:space:]]+enabled: (true|false)$' || fail "CONFIG_INVALID: context_files.$key.enabled"
    done
  else
    PENDING+=("context_files settings absent in existing config; context installation skipped pending explicit migration")
  fi
elif [[ -e $CHECKSUM ]]; then
  fail CHECKSUM_ORPHANED
fi

# Explicit sync command: requires an existing, validated configuration and runs
# only the ZCode hook synchronization. It never creates or rewrites the
# Manifest configuration.
if ((SYNC_HOOKS_ONLY)); then
  ((config_exists)) || fail "SYNC_REQUIRES_EXISTING_CONFIG: no .manifest/settings.yaml; run init first"
  sync_hooks
  echo "== MANIFEST HOOK SYNC REPORT =="
  if ((SYNC_FAILED)); then
    # Sync aborted: report the failure and exit non-zero. Never print
    # "SYNC OK" when the synchronizer refused to write.
    echo "== PENDING (${#PENDING[@]})"; printf '  %s\n' "${PENDING[@]}"
    echo "SYNC FAILED"
    exit 1
  fi
  echo "== INSTALLED (${#INSTALLED[@]})"; printf '  %s\n' "${INSTALLED[@]}"
  echo "== PENDING (${#PENDING[@]})"; printf '  %s\n' "${PENDING[@]}"
  echo "SYNC OK"
  exit 0
fi

if (( ! config_exists )); then
  if [[ -t 0 ]]; then
    read -r -p "Project name [$PROJECT_NAME]: " answer; [[ -z $answer ]] || PROJECT_NAME=$answer
    read -r -p "Project purpose [$PURPOSE]: " answer; [[ -z $answer ]] || PURPOSE=$answer
    read -r -p "Tracks [$TRACKS]: " answer; [[ -z $answer ]] || TRACKS=$answer
    case "$TRACKS" in none|code|documentation|mixed) ;; *) fail "INVALID_TRACKS: $TRACKS" ;; esac
  fi

  mkdir -p "$MK"
  todoing_enabled=false
  openspec_enabled=false
  [[ $TODOING == enabled ]] && todoing_enabled=true
  [[ $OPEN_SPEC == enabled ]] && openspec_enabled=true
  yaml_name=$(printf '%s' "$PROJECT_NAME" | perl -pe 's/\\/\\\\/g; s/"/\\"/g; s/\r/\\r/g')
  tmp=$(mktemp "$MK/.settings.yaml.XXXXXX")
  {
    printf 'format_version: 1\nproject:\n  name: "%s"\n  tracks: %s\n  created: "%s"\n' "$yaml_name" "$TRACKS" "$(date +%F)"
    printf 'components:\n  todoing:\n    enabled: %s\n  openspec:\n    enabled: %s\ncontext_files:\n' "$todoing_enabled" "$openspec_enabled"
    for i in "${!CONTEXT_IDS[@]}"; do
      state=false
      for override in "${CONTEXT_OVERRIDES[@]}"; do
        [[ ${override%%=*} == "${CONTEXT_IDS[$i]}" ]] && state=${override#*=}
      done
      [[ $state == enabled ]] && state=true || state=false
      printf '  %s:\n    enabled: %s\n' "${CONTEXT_IDS[$i]}" "$state"
    done
    printf 'checks:\n'
    for key in workflow_preflight git_hooks git_checks openspec_validation tests review_gate additional_gates; do
      printf '  %s:\n    enabled: false\n' "$key"
    done
  } >"$tmp"
  ln "$tmp" "$CONFIG" 2>/dev/null || { rm -f "$tmp"; fail CONFIG_RACE; }
  rm -f "$tmp"

  hash=$(sha256_of "$CONFIG")
  tmp=$(mktemp "$MK/.settings-checksum.XXXXXX")
  printf 'sha256sum:%s\n' "$hash" >"$tmp"
  ln "$tmp" "$CHECKSUM" 2>/dev/null || { rm -f "$tmp"; fail CHECKSUM_RACE; }
  rm -f "$tmp"

  INSTALLED+=(".manifest/settings.yaml" ".manifest/settings.yaml.sha256")
  context_settings_present=1
else
  SKIPPED+=(".manifest/settings.yaml (preserved; checksum valid)")
fi

# Hook synchronization (FR 4.3): run as part of init/update when a `hooks:`
# section is present. A configuration without a `hooks:` section is left
# untouched; enabling hooks requires an explicit migration (see hook-migrate.pl).
if grep -q '^hooks:' "$CONFIG"; then
  sync_hooks
else
  PENDING+=("hooks section absent; explicit migration required to enable hooks")
fi

tmpdir=$(mktemp -d "$PROJECT/.manifest-stage.XXXXXX") || fail STAGING_FAILED
trap 'rm -rf "$tmpdir"' EXIT

if ((context_settings_present)); then
  for i in "${!CONTEXT_IDS[@]}"; do
    id=${CONTEXT_IDS[$i]}
    state=$(grep -A2 "^  $id:" "$CONFIG" | sed -n 's/^[[:space:]]*enabled: //p')
    [[ $state == true ]] || continue

    name=${CONTEXT_FILES[$i]}
    src=$TEMPLATES/${CONTEXT_TEMPLATES[$i]}
    [[ -f $src ]] || fail "TEMPLATE_MISSING: $src"

    if [[ -e $PROJECT/$name || -L $PROJECT/$name ]]; then
      if [[ -f $PROJECT/$name || -L $PROJECT/$name ]]; then
        SKIPPED+=("$name (already exists; preserved)")
      else
        CONFLICTS+=("$name (path exists but is not a regular file)")
      fi
      continue
    fi

    rendered=$tmpdir/$name
    PROJECT_NAME="$PROJECT_NAME" PURPOSE="$PURPOSE" INITIAL_VERSION="$INITIAL_VERSION" perl -pe '
      s/\{%\s*if\s+\w+\s*%\}(.*?)\{%\s*else\s*%\}(.*?)\{%\s*endif\s*%\}/$2/gs;
      s/\{%\s*if\s+\w+\s*%\}.*?\{%\s*endif\s*%\}//gs;
      s/\{\{PROJECT_NAME\}\}/$ENV{PROJECT_NAME}/g;
      s/\{\{PROJECT_PURPOSE\}\}/$ENV{PURPOSE}/g;
      s/\{\{INITIAL_VERSION\}\}/$ENV{INITIAL_VERSION}/g;
      s/\{\{[A-Z0-9_]+\}\}//g;
    ' "$src" >"$rendered"
    chmod 644 "$rendered"
    grep -q -e '{{' -e '{%' "$rendered" && fail "TEMPLATE_RENDER_FAILED: $name"

    if ln "$rendered" "$PROJECT/$name" 2>/dev/null; then
      INSTALLED+=("$name")
    else
      SKIPPED+=("$name (appeared during install; preserved)")
    fi
  done
fi

if [[ -L $PROJECT/.gitignore ]]; then
  CONFLICTS+=(".gitignore (symbolic link; preserved)")
elif [[ -e $PROJECT/.gitignore && ! -f $PROJECT/.gitignore ]]; then
  CONFLICTS+=(".gitignore (path is not a regular file)")
elif [[ -f $PROJECT/.gitignore ]]; then
  if ! grep -Eq '^[[:space:]]*temp/([[:space:]]|$)' "$PROJECT/.gitignore"; then
    printf '\n# Manifest temporary workspace\ntemp/\n' >>"$PROJECT/.gitignore"
    INSTALLED+=(".gitignore (added temp/ exclusion)")
  else
    SKIPPED+=(".gitignore temp/ exclusion already present")
  fi
else
  printf '# Manifest temporary workspace\ntemp/\n' >"$PROJECT/.gitignore"
  INSTALLED+=(".gitignore")
fi

if grep -A1 '^  openspec:' "$CONFIG" | grep -q 'enabled: true'; then
  if [[ -L $PROJECT/openspec || ( -e $PROJECT/openspec && ! -d $PROJECT/openspec ) ]]; then
    CONFLICTS+=("openspec (path is not a real directory)")
  else
    mkdir -p "$PROJECT/openspec/specs" "$PROJECT/openspec/changes"
    if [[ ! -e $PROJECT/openspec/config.yaml ]]; then
      [[ -f $TEMPLATES/openspec-config.yaml ]] || fail OPENSPEC_TEMPLATE_MISSING
      cp "$TEMPLATES/openspec-config.yaml" "$tmpdir/openspec-config.yaml"
      chmod 644 "$tmpdir/openspec-config.yaml"
      if ln "$tmpdir/openspec-config.yaml" "$PROJECT/openspec/config.yaml" 2>/dev/null; then
        INSTALLED+=("openspec/config.yaml")
      else
        SKIPPED+=("openspec/config.yaml (appeared during install; preserved)")
      fi
    elif [[ -f $PROJECT/openspec/config.yaml || -L $PROJECT/openspec/config.yaml ]]; then
      SKIPPED+=("openspec/config.yaml (already exists; preserved)")
    else
      CONFLICTS+=("openspec/config.yaml (path exists but is not a regular file)")
    fi
  fi
fi

if grep -A1 '^  todoing:' "$CONFIG" | grep -q 'enabled: true'; then
  if command -v todoing >/dev/null 2>&1; then
    PENDING+=("Todoing binary detected; run documented non-destructive store bootstrap")
  else
    PENDING+=("Todoing enabled; user must install its binary before Todoing workflow use")
  fi
fi

if [[ -n $(git -C "$PROJECT" ls-files -- temp/) ]]; then
  PENDING+=("temp/ contains Git-tracked files; installer did not untrack or delete them")
fi

echo "== MANIFEST CONNECTION REPORT =="
echo "== INSTALLED (${#INSTALLED[@]})"; printf '  %s\n' "${INSTALLED[@]}"
echo "== PRESERVED (${#SKIPPED[@]})"; printf '  %s\n' "${SKIPPED[@]}"
echo "== PENDING (${#PENDING[@]})"; printf '  %s\n' "${PENDING[@]}"
echo "== CONFLICTS (${#CONFLICTS[@]})"; printf '  %s\n' "${CONFLICTS[@]}"
if (( ${#CONFLICTS[@]} > 0 )); then exit 3; fi
if ((SYNC_FAILED)); then
  # The Manifest configuration was written, but the ZCode hook synchronization
  # was aborted (fail-closed; the ZCode config is unchanged). Report the
  # failure and exit non-zero so the caller knows the install did not fully
  # succeed. The user can retry with an explicit --sync-hooks.
  echo "INIT FAILED (hook sync aborted; ZCode config unchanged)"
  exit 1
fi
echo "INIT OK"
 || fail "CONFIG_INVALID: checks.$key.enabled"
  done
  if grep -q '^context_files:
  tmp_checksum=$(mktemp "$MK/.settings-checksum.XXXXXX") || { rm -f "$tmp_config"; fail CONFIG_MIGRATION_STAGE_FAILED; }
  cp "$LEGACY_CONFIG" "$tmp_config" || { rm -f "$tmp_config" "$tmp_checksum"; fail CONFIG_MIGRATION_COPY_FAILED; }
  migrated_hash=$(sha256_of "$tmp_config")
  echo "sha256sum:$migrated_hash" >"$tmp_checksum"
  ln "$tmp_config" "$CONFIG" 2>/dev/null || { rm -f "$tmp_config" "$tmp_checksum"; fail CONFIG_MIGRATION_TARGET_CONFLICT; }
  ln "$tmp_checksum" "$CHECKSUM" 2>/dev/null || { rm -f "$tmp_config" "$tmp_checksum" "$CONFIG"; fail CONFIG_MIGRATION_TARGET_CONFLICT; }
  rm -f "$tmp_config" "$tmp_checksum"
  [[ $(sha256_of "$CONFIG") == "$migrated_hash" ]] || { rm -f "$CONFIG" "$CHECKSUM"; fail CONFIG_MIGRATION_VERIFY_FAILED; }
  rm -f "$LEGACY_CONFIG" "$LEGACY_CHECKSUM"
fi
if [[ -e $CONFIG ]]; then
  [[ -f $CONFIG ]] || fail CONFIG_PATH_CONFLICT
  config_exists=1
  ((COMPONENT_OVERRIDES == 0 && ${#CONTEXT_OVERRIDES[@]} == 0)) || fail "EXISTING_CONFIG_IMMUTABLE: setting overrides require an explicit configuration change"
  [[ -f $CHECKSUM ]] || fail "CHECKSUM_MISSING: refusing writes"
  expected=$(sed 's/^[^:]*://' "$CHECKSUM")
  actual=$(sha256_of "$CONFIG")
  [[ $actual == "$expected" ]] || fail "CHECKSUM_MISMATCH: $CONFIG"
  grep -q '^format_version: 1$' "$CONFIG" || fail "CONFIG_UNSUPPORTED: explicit migration required"
  for key in todoing openspec; do
    grep -A1 "^  $key:" "$CONFIG" | grep -Eq '^[[:space:]]+enabled: (true|false)$' || fail "CONFIG_INVALID: components.$key.enabled"
  done
  for key in workflow_preflight git_hooks git_checks openspec_validation tests review_gate additional_gates; do
    grep -A1 "^  $key:" "$CONFIG" | grep -Eq '^[[:space:]]+enabled: (true|false)$' || fail "CONFIG_INVALID: checks.$key.enabled"
  done
  if grep -q '^context_files:$' "$CONFIG"; then
    context_settings_present=1
    for key in "${CONTEXT_IDS[@]}"; do
      grep -A2 "^  $key:" "$CONFIG" | grep -Eq '^[[:space:]]+enabled: (true|false)$' || fail "CONFIG_INVALID: context_files.$key.enabled"
    done
  else
    PENDING+=("context_files settings absent in existing config; context installation skipped pending explicit migration")
  fi
elif [[ -e $CHECKSUM ]]; then
  fail CHECKSUM_ORPHANED
fi

# Explicit sync command: requires an existing, validated configuration and runs
# only the ZCode hook synchronization. It never creates or rewrites the
# Manifest configuration.
if ((SYNC_HOOKS_ONLY)); then
  ((config_exists)) || fail "SYNC_REQUIRES_EXISTING_CONFIG: no .manifest/settings.yaml; run init first"
  sync_hooks
  echo "== MANIFEST HOOK SYNC REPORT =="
  if ((SYNC_FAILED)); then
    # Sync aborted: report the failure and exit non-zero. Never print
    # "SYNC OK" when the synchronizer refused to write.
    echo "== PENDING (${#PENDING[@]})"; printf '  %s\n' "${PENDING[@]}"
    echo "SYNC FAILED"
    exit 1
  fi
  echo "== INSTALLED (${#INSTALLED[@]})"; printf '  %s\n' "${INSTALLED[@]}"
  echo "== PENDING (${#PENDING[@]})"; printf '  %s\n' "${PENDING[@]}"
  echo "SYNC OK"
  exit 0
fi

if (( ! config_exists )); then
  if [[ -t 0 ]]; then
    read -r -p "Project name [$PROJECT_NAME]: " answer; [[ -z $answer ]] || PROJECT_NAME=$answer
    read -r -p "Project purpose [$PURPOSE]: " answer; [[ -z $answer ]] || PURPOSE=$answer
    read -r -p "Tracks [$TRACKS]: " answer; [[ -z $answer ]] || TRACKS=$answer
    case "$TRACKS" in none|code|documentation|mixed) ;; *) fail "INVALID_TRACKS: $TRACKS" ;; esac
  fi

  mkdir -p "$MK"
  todoing_enabled=false
  openspec_enabled=false
  [[ $TODOING == enabled ]] && todoing_enabled=true
  [[ $OPEN_SPEC == enabled ]] && openspec_enabled=true
  yaml_name=$(printf '%s' "$PROJECT_NAME" | perl -pe 's/\\/\\\\/g; s/"/\\"/g; s/\r/\\r/g')
  tmp=$(mktemp "$MK/.settings.yaml.XXXXXX")
  {
    printf 'format_version: 1\nproject:\n  name: "%s"\n  tracks: %s\n  created: "%s"\n' "$yaml_name" "$TRACKS" "$(date +%F)"
    printf 'components:\n  todoing:\n    enabled: %s\n  openspec:\n    enabled: %s\ncontext_files:\n' "$todoing_enabled" "$openspec_enabled"
    for i in "${!CONTEXT_IDS[@]}"; do
      state=false
      for override in "${CONTEXT_OVERRIDES[@]}"; do
        [[ ${override%%=*} == "${CONTEXT_IDS[$i]}" ]] && state=${override#*=}
      done
      [[ $state == enabled ]] && state=true || state=false
      printf '  %s:\n    enabled: %s\n' "${CONTEXT_IDS[$i]}" "$state"
    done
    printf 'checks:\n'
    for key in workflow_preflight git_hooks git_checks openspec_validation tests review_gate additional_gates; do
      printf '  %s:\n    enabled: false\n' "$key"
    done
  } >"$tmp"
  ln "$tmp" "$CONFIG" 2>/dev/null || { rm -f "$tmp"; fail CONFIG_RACE; }
  rm -f "$tmp"

  hash=$(sha256_of "$CONFIG")
  tmp=$(mktemp "$MK/.settings-checksum.XXXXXX")
  printf 'sha256sum:%s\n' "$hash" >"$tmp"
  ln "$tmp" "$CHECKSUM" 2>/dev/null || { rm -f "$tmp"; fail CHECKSUM_RACE; }
  rm -f "$tmp"

  INSTALLED+=(".manifest/settings.yaml" ".manifest/settings.yaml.sha256")
  context_settings_present=1
else
  SKIPPED+=(".manifest/settings.yaml (preserved; checksum valid)")
fi

# Hook synchronization (FR 4.3): run as part of init/update when a `hooks:`
# section is present. A configuration without a `hooks:` section is left
# untouched; enabling hooks requires an explicit migration (see hook-migrate.pl).
if grep -q '^hooks:' "$CONFIG"; then
  sync_hooks
else
  PENDING+=("hooks section absent; explicit migration required to enable hooks")
fi

tmpdir=$(mktemp -d "$PROJECT/.manifest-stage.XXXXXX") || fail STAGING_FAILED
trap 'rm -rf "$tmpdir"' EXIT

if ((context_settings_present)); then
  for i in "${!CONTEXT_IDS[@]}"; do
    id=${CONTEXT_IDS[$i]}
    state=$(grep -A2 "^  $id:" "$CONFIG" | sed -n 's/^[[:space:]]*enabled: //p')
    [[ $state == true ]] || continue

    name=${CONTEXT_FILES[$i]}
    src=$TEMPLATES/${CONTEXT_TEMPLATES[$i]}
    [[ -f $src ]] || fail "TEMPLATE_MISSING: $src"

    if [[ -e $PROJECT/$name || -L $PROJECT/$name ]]; then
      if [[ -f $PROJECT/$name || -L $PROJECT/$name ]]; then
        SKIPPED+=("$name (already exists; preserved)")
      else
        CONFLICTS+=("$name (path exists but is not a regular file)")
      fi
      continue
    fi

    rendered=$tmpdir/$name
    PROJECT_NAME="$PROJECT_NAME" PURPOSE="$PURPOSE" INITIAL_VERSION="$INITIAL_VERSION" perl -pe '
      s/\{%\s*if\s+\w+\s*%\}(.*?)\{%\s*else\s*%\}(.*?)\{%\s*endif\s*%\}/$2/gs;
      s/\{%\s*if\s+\w+\s*%\}.*?\{%\s*endif\s*%\}//gs;
      s/\{\{PROJECT_NAME\}\}/$ENV{PROJECT_NAME}/g;
      s/\{\{PROJECT_PURPOSE\}\}/$ENV{PURPOSE}/g;
      s/\{\{INITIAL_VERSION\}\}/$ENV{INITIAL_VERSION}/g;
      s/\{\{[A-Z0-9_]+\}\}//g;
    ' "$src" >"$rendered"
    chmod 644 "$rendered"
    grep -q -e '{{' -e '{%' "$rendered" && fail "TEMPLATE_RENDER_FAILED: $name"

    if ln "$rendered" "$PROJECT/$name" 2>/dev/null; then
      INSTALLED+=("$name")
    else
      SKIPPED+=("$name (appeared during install; preserved)")
    fi
  done
fi

if [[ -L $PROJECT/.gitignore ]]; then
  CONFLICTS+=(".gitignore (symbolic link; preserved)")
elif [[ -e $PROJECT/.gitignore && ! -f $PROJECT/.gitignore ]]; then
  CONFLICTS+=(".gitignore (path is not a regular file)")
elif [[ -f $PROJECT/.gitignore ]]; then
  if ! grep -Eq '^[[:space:]]*temp/([[:space:]]|$)' "$PROJECT/.gitignore"; then
    printf '\n# Manifest temporary workspace\ntemp/\n' >>"$PROJECT/.gitignore"
    INSTALLED+=(".gitignore (added temp/ exclusion)")
  else
    SKIPPED+=(".gitignore temp/ exclusion already present")
  fi
else
  printf '# Manifest temporary workspace\ntemp/\n' >"$PROJECT/.gitignore"
  INSTALLED+=(".gitignore")
fi

if grep -A1 '^  openspec:' "$CONFIG" | grep -q 'enabled: true'; then
  if [[ -L $PROJECT/openspec || ( -e $PROJECT/openspec && ! -d $PROJECT/openspec ) ]]; then
    CONFLICTS+=("openspec (path is not a real directory)")
  else
    mkdir -p "$PROJECT/openspec/specs" "$PROJECT/openspec/changes"
    if [[ ! -e $PROJECT/openspec/config.yaml ]]; then
      [[ -f $TEMPLATES/openspec-config.yaml ]] || fail OPENSPEC_TEMPLATE_MISSING
      cp "$TEMPLATES/openspec-config.yaml" "$tmpdir/openspec-config.yaml"
      chmod 644 "$tmpdir/openspec-config.yaml"
      if ln "$tmpdir/openspec-config.yaml" "$PROJECT/openspec/config.yaml" 2>/dev/null; then
        INSTALLED+=("openspec/config.yaml")
      else
        SKIPPED+=("openspec/config.yaml (appeared during install; preserved)")
      fi
    elif [[ -f $PROJECT/openspec/config.yaml || -L $PROJECT/openspec/config.yaml ]]; then
      SKIPPED+=("openspec/config.yaml (already exists; preserved)")
    else
      CONFLICTS+=("openspec/config.yaml (path exists but is not a regular file)")
    fi
  fi
fi

if grep -A1 '^  todoing:' "$CONFIG" | grep -q 'enabled: true'; then
  if command -v todoing >/dev/null 2>&1; then
    PENDING+=("Todoing binary detected; run documented non-destructive store bootstrap")
  else
    PENDING+=("Todoing enabled; user must install its binary before Todoing workflow use")
  fi
fi

if [[ -n $(git -C "$PROJECT" ls-files -- temp/) ]]; then
  PENDING+=("temp/ contains Git-tracked files; installer did not untrack or delete them")
fi

echo "== MANIFEST CONNECTION REPORT =="
echo "== INSTALLED (${#INSTALLED[@]})"; printf '  %s\n' "${INSTALLED[@]}"
echo "== PRESERVED (${#SKIPPED[@]})"; printf '  %s\n' "${SKIPPED[@]}"
echo "== PENDING (${#PENDING[@]})"; printf '  %s\n' "${PENDING[@]}"
echo "== CONFLICTS (${#CONFLICTS[@]})"; printf '  %s\n' "${CONFLICTS[@]}"
if (( ${#CONFLICTS[@]} > 0 )); then exit 3; fi
if ((SYNC_FAILED)); then
  # The Manifest configuration was written, but the ZCode hook synchronization
  # was aborted (fail-closed; the ZCode config is unchanged). Report the
  # failure and exit non-zero so the caller knows the install did not fully
  # succeed. The user can retry with an explicit --sync-hooks.
  echo "INIT FAILED (hook sync aborted; ZCode config unchanged)"
  exit 1
fi
echo "INIT OK"
 "$LEGACY_CONFIG"; then
    for key in "${CONTEXT_IDS[@]}"; do
      grep -A2 "^  $key:" "$LEGACY_CONFIG" | grep -Eq '^[[:space:]]+enabled: (true|false)
  tmp_checksum=$(mktemp "$MK/.settings-checksum.XXXXXX") || { rm -f "$tmp_config"; fail CONFIG_MIGRATION_STAGE_FAILED; }
  cp "$LEGACY_CONFIG" "$tmp_config" || { rm -f "$tmp_config" "$tmp_checksum"; fail CONFIG_MIGRATION_COPY_FAILED; }
  migrated_hash=$(sha256_of "$tmp_config")
  echo "sha256sum:$migrated_hash" >"$tmp_checksum"
  ln "$tmp_config" "$CONFIG" 2>/dev/null || { rm -f "$tmp_config" "$tmp_checksum"; fail CONFIG_MIGRATION_TARGET_CONFLICT; }
  ln "$tmp_checksum" "$CHECKSUM" 2>/dev/null || { rm -f "$tmp_config" "$tmp_checksum" "$CONFIG"; fail CONFIG_MIGRATION_TARGET_CONFLICT; }
  rm -f "$tmp_config" "$tmp_checksum"
  [[ $(sha256_of "$CONFIG") == "$migrated_hash" ]] || { rm -f "$CONFIG" "$CHECKSUM"; fail CONFIG_MIGRATION_VERIFY_FAILED; }
  rm -f "$LEGACY_CONFIG" "$LEGACY_CHECKSUM"
fi
if [[ -e $CONFIG ]]; then
  [[ -f $CONFIG ]] || fail CONFIG_PATH_CONFLICT
  config_exists=1
  ((COMPONENT_OVERRIDES == 0 && ${#CONTEXT_OVERRIDES[@]} == 0)) || fail "EXISTING_CONFIG_IMMUTABLE: setting overrides require an explicit configuration change"
  [[ -f $CHECKSUM ]] || fail "CHECKSUM_MISSING: refusing writes"
  expected=$(sed 's/^[^:]*://' "$CHECKSUM")
  actual=$(sha256_of "$CONFIG")
  [[ $actual == "$expected" ]] || fail "CHECKSUM_MISMATCH: $CONFIG"
  grep -q '^format_version: 1$' "$CONFIG" || fail "CONFIG_UNSUPPORTED: explicit migration required"
  for key in todoing openspec; do
    grep -A1 "^  $key:" "$CONFIG" | grep -Eq '^[[:space:]]+enabled: (true|false)$' || fail "CONFIG_INVALID: components.$key.enabled"
  done
  for key in workflow_preflight git_hooks git_checks openspec_validation tests review_gate additional_gates; do
    grep -A1 "^  $key:" "$CONFIG" | grep -Eq '^[[:space:]]+enabled: (true|false)$' || fail "CONFIG_INVALID: checks.$key.enabled"
  done
  if grep -q '^context_files:$' "$CONFIG"; then
    context_settings_present=1
    for key in "${CONTEXT_IDS[@]}"; do
      grep -A2 "^  $key:" "$CONFIG" | grep -Eq '^[[:space:]]+enabled: (true|false)$' || fail "CONFIG_INVALID: context_files.$key.enabled"
    done
  else
    PENDING+=("context_files settings absent in existing config; context installation skipped pending explicit migration")
  fi
elif [[ -e $CHECKSUM ]]; then
  fail CHECKSUM_ORPHANED
fi

# Explicit sync command: requires an existing, validated configuration and runs
# only the ZCode hook synchronization. It never creates or rewrites the
# Manifest configuration.
if ((SYNC_HOOKS_ONLY)); then
  ((config_exists)) || fail "SYNC_REQUIRES_EXISTING_CONFIG: no .manifest/settings.yaml; run init first"
  sync_hooks
  echo "== MANIFEST HOOK SYNC REPORT =="
  if ((SYNC_FAILED)); then
    # Sync aborted: report the failure and exit non-zero. Never print
    # "SYNC OK" when the synchronizer refused to write.
    echo "== PENDING (${#PENDING[@]})"; printf '  %s\n' "${PENDING[@]}"
    echo "SYNC FAILED"
    exit 1
  fi
  echo "== INSTALLED (${#INSTALLED[@]})"; printf '  %s\n' "${INSTALLED[@]}"
  echo "== PENDING (${#PENDING[@]})"; printf '  %s\n' "${PENDING[@]}"
  echo "SYNC OK"
  exit 0
fi

if (( ! config_exists )); then
  if [[ -t 0 ]]; then
    read -r -p "Project name [$PROJECT_NAME]: " answer; [[ -z $answer ]] || PROJECT_NAME=$answer
    read -r -p "Project purpose [$PURPOSE]: " answer; [[ -z $answer ]] || PURPOSE=$answer
    read -r -p "Tracks [$TRACKS]: " answer; [[ -z $answer ]] || TRACKS=$answer
    case "$TRACKS" in none|code|documentation|mixed) ;; *) fail "INVALID_TRACKS: $TRACKS" ;; esac
  fi

  mkdir -p "$MK"
  todoing_enabled=false
  openspec_enabled=false
  [[ $TODOING == enabled ]] && todoing_enabled=true
  [[ $OPEN_SPEC == enabled ]] && openspec_enabled=true
  yaml_name=$(printf '%s' "$PROJECT_NAME" | perl -pe 's/\\/\\\\/g; s/"/\\"/g; s/\r/\\r/g')
  tmp=$(mktemp "$MK/.settings.yaml.XXXXXX")
  {
    printf 'format_version: 1\nproject:\n  name: "%s"\n  tracks: %s\n  created: "%s"\n' "$yaml_name" "$TRACKS" "$(date +%F)"
    printf 'components:\n  todoing:\n    enabled: %s\n  openspec:\n    enabled: %s\ncontext_files:\n' "$todoing_enabled" "$openspec_enabled"
    for i in "${!CONTEXT_IDS[@]}"; do
      state=false
      for override in "${CONTEXT_OVERRIDES[@]}"; do
        [[ ${override%%=*} == "${CONTEXT_IDS[$i]}" ]] && state=${override#*=}
      done
      [[ $state == enabled ]] && state=true || state=false
      printf '  %s:\n    enabled: %s\n' "${CONTEXT_IDS[$i]}" "$state"
    done
    printf 'checks:\n'
    for key in workflow_preflight git_hooks git_checks openspec_validation tests review_gate additional_gates; do
      printf '  %s:\n    enabled: false\n' "$key"
    done
  } >"$tmp"
  ln "$tmp" "$CONFIG" 2>/dev/null || { rm -f "$tmp"; fail CONFIG_RACE; }
  rm -f "$tmp"

  hash=$(sha256_of "$CONFIG")
  tmp=$(mktemp "$MK/.settings-checksum.XXXXXX")
  printf 'sha256sum:%s\n' "$hash" >"$tmp"
  ln "$tmp" "$CHECKSUM" 2>/dev/null || { rm -f "$tmp"; fail CHECKSUM_RACE; }
  rm -f "$tmp"

  INSTALLED+=(".manifest/settings.yaml" ".manifest/settings.yaml.sha256")
  context_settings_present=1
else
  SKIPPED+=(".manifest/settings.yaml (preserved; checksum valid)")
fi

# Hook synchronization (FR 4.3): run as part of init/update when a `hooks:`
# section is present. A configuration without a `hooks:` section is left
# untouched; enabling hooks requires an explicit migration (see hook-migrate.pl).
if grep -q '^hooks:' "$CONFIG"; then
  sync_hooks
else
  PENDING+=("hooks section absent; explicit migration required to enable hooks")
fi

tmpdir=$(mktemp -d "$PROJECT/.manifest-stage.XXXXXX") || fail STAGING_FAILED
trap 'rm -rf "$tmpdir"' EXIT

if ((context_settings_present)); then
  for i in "${!CONTEXT_IDS[@]}"; do
    id=${CONTEXT_IDS[$i]}
    state=$(grep -A2 "^  $id:" "$CONFIG" | sed -n 's/^[[:space:]]*enabled: //p')
    [[ $state == true ]] || continue

    name=${CONTEXT_FILES[$i]}
    src=$TEMPLATES/${CONTEXT_TEMPLATES[$i]}
    [[ -f $src ]] || fail "TEMPLATE_MISSING: $src"

    if [[ -e $PROJECT/$name || -L $PROJECT/$name ]]; then
      if [[ -f $PROJECT/$name || -L $PROJECT/$name ]]; then
        SKIPPED+=("$name (already exists; preserved)")
      else
        CONFLICTS+=("$name (path exists but is not a regular file)")
      fi
      continue
    fi

    rendered=$tmpdir/$name
    PROJECT_NAME="$PROJECT_NAME" PURPOSE="$PURPOSE" INITIAL_VERSION="$INITIAL_VERSION" perl -pe '
      s/\{%\s*if\s+\w+\s*%\}(.*?)\{%\s*else\s*%\}(.*?)\{%\s*endif\s*%\}/$2/gs;
      s/\{%\s*if\s+\w+\s*%\}.*?\{%\s*endif\s*%\}//gs;
      s/\{\{PROJECT_NAME\}\}/$ENV{PROJECT_NAME}/g;
      s/\{\{PROJECT_PURPOSE\}\}/$ENV{PURPOSE}/g;
      s/\{\{INITIAL_VERSION\}\}/$ENV{INITIAL_VERSION}/g;
      s/\{\{[A-Z0-9_]+\}\}//g;
    ' "$src" >"$rendered"
    chmod 644 "$rendered"
    grep -q -e '{{' -e '{%' "$rendered" && fail "TEMPLATE_RENDER_FAILED: $name"

    if ln "$rendered" "$PROJECT/$name" 2>/dev/null; then
      INSTALLED+=("$name")
    else
      SKIPPED+=("$name (appeared during install; preserved)")
    fi
  done
fi

if [[ -L $PROJECT/.gitignore ]]; then
  CONFLICTS+=(".gitignore (symbolic link; preserved)")
elif [[ -e $PROJECT/.gitignore && ! -f $PROJECT/.gitignore ]]; then
  CONFLICTS+=(".gitignore (path is not a regular file)")
elif [[ -f $PROJECT/.gitignore ]]; then
  if ! grep -Eq '^[[:space:]]*temp/([[:space:]]|$)' "$PROJECT/.gitignore"; then
    printf '\n# Manifest temporary workspace\ntemp/\n' >>"$PROJECT/.gitignore"
    INSTALLED+=(".gitignore (added temp/ exclusion)")
  else
    SKIPPED+=(".gitignore temp/ exclusion already present")
  fi
else
  printf '# Manifest temporary workspace\ntemp/\n' >"$PROJECT/.gitignore"
  INSTALLED+=(".gitignore")
fi

if grep -A1 '^  openspec:' "$CONFIG" | grep -q 'enabled: true'; then
  if [[ -L $PROJECT/openspec || ( -e $PROJECT/openspec && ! -d $PROJECT/openspec ) ]]; then
    CONFLICTS+=("openspec (path is not a real directory)")
  else
    mkdir -p "$PROJECT/openspec/specs" "$PROJECT/openspec/changes"
    if [[ ! -e $PROJECT/openspec/config.yaml ]]; then
      [[ -f $TEMPLATES/openspec-config.yaml ]] || fail OPENSPEC_TEMPLATE_MISSING
      cp "$TEMPLATES/openspec-config.yaml" "$tmpdir/openspec-config.yaml"
      chmod 644 "$tmpdir/openspec-config.yaml"
      if ln "$tmpdir/openspec-config.yaml" "$PROJECT/openspec/config.yaml" 2>/dev/null; then
        INSTALLED+=("openspec/config.yaml")
      else
        SKIPPED+=("openspec/config.yaml (appeared during install; preserved)")
      fi
    elif [[ -f $PROJECT/openspec/config.yaml || -L $PROJECT/openspec/config.yaml ]]; then
      SKIPPED+=("openspec/config.yaml (already exists; preserved)")
    else
      CONFLICTS+=("openspec/config.yaml (path exists but is not a regular file)")
    fi
  fi
fi

if grep -A1 '^  todoing:' "$CONFIG" | grep -q 'enabled: true'; then
  if command -v todoing >/dev/null 2>&1; then
    PENDING+=("Todoing binary detected; run documented non-destructive store bootstrap")
  else
    PENDING+=("Todoing enabled; user must install its binary before Todoing workflow use")
  fi
fi

if [[ -n $(git -C "$PROJECT" ls-files -- temp/) ]]; then
  PENDING+=("temp/ contains Git-tracked files; installer did not untrack or delete them")
fi

echo "== MANIFEST CONNECTION REPORT =="
echo "== INSTALLED (${#INSTALLED[@]})"; printf '  %s\n' "${INSTALLED[@]}"
echo "== PRESERVED (${#SKIPPED[@]})"; printf '  %s\n' "${SKIPPED[@]}"
echo "== PENDING (${#PENDING[@]})"; printf '  %s\n' "${PENDING[@]}"
echo "== CONFLICTS (${#CONFLICTS[@]})"; printf '  %s\n' "${CONFLICTS[@]}"
if (( ${#CONFLICTS[@]} > 0 )); then exit 3; fi
if ((SYNC_FAILED)); then
  # The Manifest configuration was written, but the ZCode hook synchronization
  # was aborted (fail-closed; the ZCode config is unchanged). Report the
  # failure and exit non-zero so the caller knows the install did not fully
  # succeed. The user can retry with an explicit --sync-hooks.
  echo "INIT FAILED (hook sync aborted; ZCode config unchanged)"
  exit 1
fi
echo "INIT OK"
 || fail "CONFIG_INVALID: context_files.$key.enabled"
    done
  fi
  tmp_config=$(mktemp "$MK/.settings.yaml.XXXXXX") || fail CONFIG_MIGRATION_STAGE_FAILED
  tmp_checksum=$(mktemp "$MK/.settings-checksum.XXXXXX") || { rm -f "$tmp_config"; fail CONFIG_MIGRATION_STAGE_FAILED; }
  cp "$LEGACY_CONFIG" "$tmp_config" || { rm -f "$tmp_config" "$tmp_checksum"; fail CONFIG_MIGRATION_COPY_FAILED; }
  migrated_hash=$(sha256_of "$tmp_config")
  echo "sha256sum:$migrated_hash" >"$tmp_checksum"
  ln "$tmp_config" "$CONFIG" 2>/dev/null || { rm -f "$tmp_config" "$tmp_checksum"; fail CONFIG_MIGRATION_TARGET_CONFLICT; }
  ln "$tmp_checksum" "$CHECKSUM" 2>/dev/null || { rm -f "$tmp_config" "$tmp_checksum" "$CONFIG"; fail CONFIG_MIGRATION_TARGET_CONFLICT; }
  rm -f "$tmp_config" "$tmp_checksum"
  [[ $(sha256_of "$CONFIG") == "$migrated_hash" ]] || { rm -f "$CONFIG" "$CHECKSUM"; fail CONFIG_MIGRATION_VERIFY_FAILED; }
  rm -f "$LEGACY_CONFIG" "$LEGACY_CHECKSUM"
fi
if [[ -e $CONFIG ]]; then
  [[ -f $CONFIG ]] || fail CONFIG_PATH_CONFLICT
  config_exists=1
  ((COMPONENT_OVERRIDES == 0 && ${#CONTEXT_OVERRIDES[@]} == 0)) || fail "EXISTING_CONFIG_IMMUTABLE: setting overrides require an explicit configuration change"
  [[ -f $CHECKSUM ]] || fail "CHECKSUM_MISSING: refusing writes"
  expected=$(sed 's/^[^:]*://' "$CHECKSUM")
  actual=$(sha256_of "$CONFIG")
  [[ $actual == "$expected" ]] || fail "CHECKSUM_MISMATCH: $CONFIG"
  grep -q '^format_version: 1$' "$CONFIG" || fail "CONFIG_UNSUPPORTED: explicit migration required"
  for key in todoing openspec; do
    grep -A1 "^  $key:" "$CONFIG" | grep -Eq '^[[:space:]]+enabled: (true|false)$' || fail "CONFIG_INVALID: components.$key.enabled"
  done
  for key in workflow_preflight git_hooks git_checks openspec_validation tests review_gate additional_gates; do
    grep -A1 "^  $key:" "$CONFIG" | grep -Eq '^[[:space:]]+enabled: (true|false)$' || fail "CONFIG_INVALID: checks.$key.enabled"
  done
  if grep -q '^context_files:$' "$CONFIG"; then
    context_settings_present=1
    for key in "${CONTEXT_IDS[@]}"; do
      grep -A2 "^  $key:" "$CONFIG" | grep -Eq '^[[:space:]]+enabled: (true|false)$' || fail "CONFIG_INVALID: context_files.$key.enabled"
    done
  else
    PENDING+=("context_files settings absent in existing config; context installation skipped pending explicit migration")
  fi
elif [[ -e $CHECKSUM ]]; then
  fail CHECKSUM_ORPHANED
fi

# Explicit sync command: requires an existing, validated configuration and runs
# only the ZCode hook synchronization. It never creates or rewrites the
# Manifest configuration.
if ((SYNC_HOOKS_ONLY)); then
  ((config_exists)) || fail "SYNC_REQUIRES_EXISTING_CONFIG: no .manifest/settings.yaml; run init first"
  sync_hooks
  echo "== MANIFEST HOOK SYNC REPORT =="
  if ((SYNC_FAILED)); then
    # Sync aborted: report the failure and exit non-zero. Never print
    # "SYNC OK" when the synchronizer refused to write.
    echo "== PENDING (${#PENDING[@]})"; printf '  %s\n' "${PENDING[@]}"
    echo "SYNC FAILED"
    exit 1
  fi
  echo "== INSTALLED (${#INSTALLED[@]})"; printf '  %s\n' "${INSTALLED[@]}"
  echo "== PENDING (${#PENDING[@]})"; printf '  %s\n' "${PENDING[@]}"
  echo "SYNC OK"
  exit 0
fi

if (( ! config_exists )); then
  if [[ -t 0 ]]; then
    read -r -p "Project name [$PROJECT_NAME]: " answer; [[ -z $answer ]] || PROJECT_NAME=$answer
    read -r -p "Project purpose [$PURPOSE]: " answer; [[ -z $answer ]] || PURPOSE=$answer
    read -r -p "Tracks [$TRACKS]: " answer; [[ -z $answer ]] || TRACKS=$answer
    case "$TRACKS" in none|code|documentation|mixed) ;; *) fail "INVALID_TRACKS: $TRACKS" ;; esac
  fi

  mkdir -p "$MK"
  todoing_enabled=false
  openspec_enabled=false
  [[ $TODOING == enabled ]] && todoing_enabled=true
  [[ $OPEN_SPEC == enabled ]] && openspec_enabled=true
  yaml_name=$(printf '%s' "$PROJECT_NAME" | perl -pe 's/\\/\\\\/g; s/"/\\"/g; s/\r/\\r/g')
  tmp=$(mktemp "$MK/.settings.yaml.XXXXXX")
  {
    printf 'format_version: 1\nproject:\n  name: "%s"\n  tracks: %s\n  created: "%s"\n' "$yaml_name" "$TRACKS" "$(date +%F)"
    printf 'components:\n  todoing:\n    enabled: %s\n  openspec:\n    enabled: %s\ncontext_files:\n' "$todoing_enabled" "$openspec_enabled"
    for i in "${!CONTEXT_IDS[@]}"; do
      state=false
      for override in "${CONTEXT_OVERRIDES[@]}"; do
        [[ ${override%%=*} == "${CONTEXT_IDS[$i]}" ]] && state=${override#*=}
      done
      [[ $state == enabled ]] && state=true || state=false
      printf '  %s:\n    enabled: %s\n' "${CONTEXT_IDS[$i]}" "$state"
    done
    printf 'checks:\n'
    for key in workflow_preflight git_hooks git_checks openspec_validation tests review_gate additional_gates; do
      printf '  %s:\n    enabled: false\n' "$key"
    done
  } >"$tmp"
  ln "$tmp" "$CONFIG" 2>/dev/null || { rm -f "$tmp"; fail CONFIG_RACE; }
  rm -f "$tmp"

  hash=$(sha256_of "$CONFIG")
  tmp=$(mktemp "$MK/.settings-checksum.XXXXXX")
  printf 'sha256sum:%s\n' "$hash" >"$tmp"
  ln "$tmp" "$CHECKSUM" 2>/dev/null || { rm -f "$tmp"; fail CHECKSUM_RACE; }
  rm -f "$tmp"

  INSTALLED+=(".manifest/settings.yaml" ".manifest/settings.yaml.sha256")
  context_settings_present=1
else
  SKIPPED+=(".manifest/settings.yaml (preserved; checksum valid)")
fi

# Hook synchronization (FR 4.3): run as part of init/update when a `hooks:`
# section is present. A configuration without a `hooks:` section is left
# untouched; enabling hooks requires an explicit migration (see hook-migrate.pl).
if grep -q '^hooks:' "$CONFIG"; then
  sync_hooks
else
  PENDING+=("hooks section absent; explicit migration required to enable hooks")
fi

tmpdir=$(mktemp -d "$PROJECT/.manifest-stage.XXXXXX") || fail STAGING_FAILED
trap 'rm -rf "$tmpdir"' EXIT

if ((context_settings_present)); then
  for i in "${!CONTEXT_IDS[@]}"; do
    id=${CONTEXT_IDS[$i]}
    state=$(grep -A2 "^  $id:" "$CONFIG" | sed -n 's/^[[:space:]]*enabled: //p')
    [[ $state == true ]] || continue

    name=${CONTEXT_FILES[$i]}
    src=$TEMPLATES/${CONTEXT_TEMPLATES[$i]}
    [[ -f $src ]] || fail "TEMPLATE_MISSING: $src"

    if [[ -e $PROJECT/$name || -L $PROJECT/$name ]]; then
      if [[ -f $PROJECT/$name || -L $PROJECT/$name ]]; then
        SKIPPED+=("$name (already exists; preserved)")
      else
        CONFLICTS+=("$name (path exists but is not a regular file)")
      fi
      continue
    fi

    rendered=$tmpdir/$name
    PROJECT_NAME="$PROJECT_NAME" PURPOSE="$PURPOSE" INITIAL_VERSION="$INITIAL_VERSION" perl -pe '
      s/\{%\s*if\s+\w+\s*%\}(.*?)\{%\s*else\s*%\}(.*?)\{%\s*endif\s*%\}/$2/gs;
      s/\{%\s*if\s+\w+\s*%\}.*?\{%\s*endif\s*%\}//gs;
      s/\{\{PROJECT_NAME\}\}/$ENV{PROJECT_NAME}/g;
      s/\{\{PROJECT_PURPOSE\}\}/$ENV{PURPOSE}/g;
      s/\{\{INITIAL_VERSION\}\}/$ENV{INITIAL_VERSION}/g;
      s/\{\{[A-Z0-9_]+\}\}//g;
    ' "$src" >"$rendered"
    chmod 644 "$rendered"
    grep -q -e '{{' -e '{%' "$rendered" && fail "TEMPLATE_RENDER_FAILED: $name"

    if ln "$rendered" "$PROJECT/$name" 2>/dev/null; then
      INSTALLED+=("$name")
    else
      SKIPPED+=("$name (appeared during install; preserved)")
    fi
  done
fi

if [[ -L $PROJECT/.gitignore ]]; then
  CONFLICTS+=(".gitignore (symbolic link; preserved)")
elif [[ -e $PROJECT/.gitignore && ! -f $PROJECT/.gitignore ]]; then
  CONFLICTS+=(".gitignore (path is not a regular file)")
elif [[ -f $PROJECT/.gitignore ]]; then
  if ! grep -Eq '^[[:space:]]*temp/([[:space:]]|$)' "$PROJECT/.gitignore"; then
    printf '\n# Manifest temporary workspace\ntemp/\n' >>"$PROJECT/.gitignore"
    INSTALLED+=(".gitignore (added temp/ exclusion)")
  else
    SKIPPED+=(".gitignore temp/ exclusion already present")
  fi
else
  printf '# Manifest temporary workspace\ntemp/\n' >"$PROJECT/.gitignore"
  INSTALLED+=(".gitignore")
fi

if grep -A1 '^  openspec:' "$CONFIG" | grep -q 'enabled: true'; then
  if [[ -L $PROJECT/openspec || ( -e $PROJECT/openspec && ! -d $PROJECT/openspec ) ]]; then
    CONFLICTS+=("openspec (path is not a real directory)")
  else
    mkdir -p "$PROJECT/openspec/specs" "$PROJECT/openspec/changes"
    if [[ ! -e $PROJECT/openspec/config.yaml ]]; then
      [[ -f $TEMPLATES/openspec-config.yaml ]] || fail OPENSPEC_TEMPLATE_MISSING
      cp "$TEMPLATES/openspec-config.yaml" "$tmpdir/openspec-config.yaml"
      chmod 644 "$tmpdir/openspec-config.yaml"
      if ln "$tmpdir/openspec-config.yaml" "$PROJECT/openspec/config.yaml" 2>/dev/null; then
        INSTALLED+=("openspec/config.yaml")
      else
        SKIPPED+=("openspec/config.yaml (appeared during install; preserved)")
      fi
    elif [[ -f $PROJECT/openspec/config.yaml || -L $PROJECT/openspec/config.yaml ]]; then
      SKIPPED+=("openspec/config.yaml (already exists; preserved)")
    else
      CONFLICTS+=("openspec/config.yaml (path exists but is not a regular file)")
    fi
  fi
fi

if grep -A1 '^  todoing:' "$CONFIG" | grep -q 'enabled: true'; then
  if command -v todoing >/dev/null 2>&1; then
    PENDING+=("Todoing binary detected; run documented non-destructive store bootstrap")
  else
    PENDING+=("Todoing enabled; user must install its binary before Todoing workflow use")
  fi
fi

if [[ -n $(git -C "$PROJECT" ls-files -- temp/) ]]; then
  PENDING+=("temp/ contains Git-tracked files; installer did not untrack or delete them")
fi

echo "== MANIFEST CONNECTION REPORT =="
echo "== INSTALLED (${#INSTALLED[@]})"; printf '  %s\n' "${INSTALLED[@]}"
echo "== PRESERVED (${#SKIPPED[@]})"; printf '  %s\n' "${SKIPPED[@]}"
echo "== PENDING (${#PENDING[@]})"; printf '  %s\n' "${PENDING[@]}"
echo "== CONFLICTS (${#CONFLICTS[@]})"; printf '  %s\n' "${CONFLICTS[@]}"
if (( ${#CONFLICTS[@]} > 0 )); then exit 3; fi
if ((SYNC_FAILED)); then
  # The Manifest configuration was written, but the ZCode hook synchronization
  # was aborted (fail-closed; the ZCode config is unchanged). Report the
  # failure and exit non-zero so the caller knows the install did not fully
  # succeed. The user can retry with an explicit --sync-hooks.
  echo "INIT FAILED (hook sync aborted; ZCode config unchanged)"
  exit 1
fi
echo "INIT OK"
