#!/usr/bin/env sh
set -eu

TARGET_PATH="$(pwd)"
USER_SET_TARGET="false"
REPOSITORY="${CODEBASE_LEARNING_FLOW_REPOSITORY:-legrab/codebase-learning-flow}"
REF="${CODEBASE_LEARNING_FLOW_REF:-main}"
RELEASE_TAG=""
PACKAGE_FILE=""
MODE="fail"
SCOPE="repository"
PROFILE="auto"
EXTENSION="auto"
SKIP_ROOT_AGENTS="false"
ROOT_AGENTS_MODE="auto"
SKIP_SKILLS="false"
VAULT_INIT="false"
VAULT_REGISTER="false"
VAULT_PATH=""

usage() {
    cat <<'EOF'
Usage: install.sh [options]

Options:
  --target PATH                    Target directory; defaults to the current repository, or to the
                                    global root when --scope global is used
  --repository OWNER/REPO          Public template repository
  --ref REF                        Branch, tag, or commit reference (development checkout path)
  --release TAG                    Exact published release tag (e.g. v0.9.0); preferred for team/enterprise installs.
                                    Downloads the packaged, checksum-verified release artifact instead of a mutable
                                    source snapshot. "latest" is deliberately not supported: pin an exact tag.
  --scope repository|global|linked Where framework content is installed:
                                    repository (default) installs everything into one repository;
                                    global installs framework-owned instructions and skills into
                                    $HOME/.agents so every repository shares them;
                                    linked adds only this repository's own learning state and uses
                                    an existing global installation for everything else
  --profile auto|minimal|full      Learning profile; auto keeps an existing profile and defaults new installs to minimal
  --extension auto|none|NAME[,NAME...] Additive extension set; auto keeps the installed set and defaults new installs to none
  --mode fail|merge|update|replace Existing-framework behavior
  --root-agents MODE               auto|integrate|initialize|preserve|skip
  --skip-root-agents               Alias for --root-agents skip
  --skip-skills                    Do not install or update managed skills
  --vault-init                     Initialize or refresh a local-only LearningVault
  --vault-register                 Register this linked repository after installation
  --vault-path PATH                Override $HOME/LearningVault
  -h, --help                       Show this help

--ref and --release are mutually exclusive.
The global root can be overridden with CODEBASE_LEARNING_FLOW_HOME.
The vault root can be overridden with CODEBASE_LEARNING_VAULT.
EOF
}

log() {
    printf '%s\n' "[learning-flow] $*"
}

resolve_global_root() {
    if [ -n "${CODEBASE_LEARNING_FLOW_HOME:-}" ]; then
        printf '%s\n' "$CODEBASE_LEARNING_FLOW_HOME"
        return
    fi
    home_directory="${HOME:-}"
    [ -n "$home_directory" ] || home_directory="${USERPROFILE:-}"
    if [ -z "$home_directory" ]; then
        echo "Cannot resolve the global root: neither HOME nor USERPROFILE is set. Pass --target or set CODEBASE_LEARNING_FLOW_HOME." >&2
        exit 1
    fi
    printf '%s\n' "$home_directory/.agents"
}

resolve_learning_vault_root() {
    if [ -n "$VAULT_PATH" ]; then
        printf '%s\n' "$VAULT_PATH"
        return
    fi
    if [ -n "${CODEBASE_LEARNING_VAULT:-}" ]; then
        printf '%s\n' "$CODEBASE_LEARNING_VAULT"
        return
    fi
    [ -n "${HOME:-}" ] || {
        echo "Cannot resolve LearningVault: pass --vault-path or set CODEBASE_LEARNING_VAULT." >&2
        exit 1
    }
    printf '%s\n' "$HOME/LearningVault"
}

read_marker_field() {
    marker="$1"
    field="$2"
    [ -f "$marker" ] || return 0
    sed -n "s/^$field:[[:space:]]*//p" "$marker" | sed -n '1{s/[[:space:]]*$//;p;}'
}

write_install_scope_marker() {
    marker="$1"
    scope_value="$2"
    version_value="$3"
    global_version_value="$4"

    mkdir -p "$(dirname "$marker")"
    {
        printf 'scope: %s\n' "$scope_value"
        printf 'version: %s\n' "$version_value"
        [ -z "$global_version_value" ] || printf 'global-version: %s\n' "$global_version_value"
    } > "$marker"
}

initialize_local_learning_workspace() {
    target_root="$1"
    history_template="$2"
    skip_gitignore="${3:-false}"
    ignore_path="$target_root/.gitignore"
    local_root="$target_root/.local"
    changed="false"

    [ -f "$history_template" ] || { echo "Local learning-history template is missing: $history_template" >&2; exit 1; }
    if [ -e "$ignore_path" ] && [ ! -f "$ignore_path" ]; then
        echo "$ignore_path exists but is not a file." >&2
        exit 1
    fi
    if [ "$skip_gitignore" != "true" ] && { [ ! -f "$ignore_path" ] || ! grep -Eq '^[[:space:]]*/?\.local/?[[:space:]]*$' "$ignore_path"; }; then
        if [ -s "$ignore_path" ]; then printf '\n/.local/\n' >> "$ignore_path"; else printf '/.local/\n' > "$ignore_path"; fi
        changed="true"
    fi

    if [ -e "$local_root" ] && [ ! -d "$local_root" ]; then
        echo "$local_root exists but is not a directory." >&2
        exit 1
    fi
    for directory in "$local_root" "$local_root/sessions" "$local_root/follow-ups"; do
        if [ ! -d "$directory" ]; then mkdir -p "$directory"; changed="true"; fi
    done
    if [ ! -e "$local_root/learning-history.md" ]; then
        cp "$history_template" "$local_root/learning-history.md"
        changed="true"
    elif [ ! -f "$local_root/learning-history.md" ]; then
        echo "$local_root/learning-history.md exists but is not a file." >&2
        exit 1
    fi

    if [ "$changed" = "true" ]; then log "Initialized private learning state under .local/"; fi
}

initialize_learning_vault() {
    vault_root="$1"
    template_root="$2"
    powershell_script="$3"
    shell_script="$4"

    command -v git >/dev/null 2>&1 || { echo "Git is required to initialize LearningVault." >&2; exit 1; }
    mkdir -p "$vault_root"
    vault_top="$(git -C "$vault_root" rev-parse --show-toplevel 2>/dev/null || true)"
    if [ -n "$vault_top" ]; then vault_top="$(cd "$vault_top" && pwd -P)"; fi
    if [ "$vault_top" != "$vault_root" ]; then
        git -C "$vault_root" init >/dev/null
        log "Initialized local LearningVault Git repository at $vault_root"
    fi
    mkdir -p "$vault_root/repositories" "$vault_root/scripts"
    for name in README.md AGENTS.md .gitignore; do
        [ -e "$vault_root/$name" ] || cp "$template_root/$name" "$vault_root/$name"
    done
    cp "$powershell_script" "$vault_root/scripts/register-vault.ps1"
    cp "$shell_script" "$vault_root/scripts/register-vault.sh"
    chmod +x "$vault_root/scripts/register-vault.sh" 2>/dev/null || true
    if [ -n "$(git -C "$vault_root" remote 2>/dev/null || true)" ]; then
        log "WARNING: LearningVault already has a Git remote. The installer did not modify it."
    fi
    log "LearningVault ready at $vault_root"
}

has_learning_vault_registration() {
    repository_root="$1"
    command -v git >/dev/null 2>&1 || return 1
    git_directory="$(git -C "$repository_root" rev-parse --git-dir 2>/dev/null || true)"
    [ -n "$git_directory" ] || return 1
    case "$git_directory" in /*) ;; *) git_directory="$repository_root/$git_directory" ;; esac
    [ -f "$git_directory/info/exclude" ] || return 1
    grep -Fqx '# codebase-learning-flow-vault:start' "$git_directory/info/exclude"
}

require_value() {
    option="$1"
    remaining="$2"
    [ "$remaining" -ge 2 ] || {
        echo "$option requires a value." >&2
        exit 2
    }
}

require_download_tool() {
    if command -v curl >/dev/null 2>&1; then
        DOWNLOAD_CMD="curl"
    elif command -v wget >/dev/null 2>&1; then
        DOWNLOAD_CMD="wget"
    else
        echo "The installer requires curl or wget." >&2
        exit 1
    fi
}

download_file() {
    url="$1"
    output="$2"

    if [ "$DOWNLOAD_CMD" = "curl" ]; then
        curl -fsSL \
            -H 'Cache-Control: no-cache, no-store, max-age=0' \
            -H 'Pragma: no-cache' \
            "$url" -o "$output"
    else
        wget -q \
            --header='Cache-Control: no-cache, no-store, max-age=0' \
            --header='Pragma: no-cache' \
            "$url" -O "$output"
    fi
}

require_checksum_tool() {
    if command -v sha256sum >/dev/null 2>&1; then
        CHECKSUM_CMD="sha256sum"
    elif command -v shasum >/dev/null 2>&1; then
        CHECKSUM_CMD="shasum"
    elif command -v openssl >/dev/null 2>&1; then
        CHECKSUM_CMD="openssl"
    else
        echo "Release installation requires sha256sum, shasum, or openssl." >&2
        exit 1
    fi
}

sha256_of() {
    file="$1"
    case "$CHECKSUM_CMD" in
        sha256sum) sha256sum "$file" | awk '{print $1}' ;;
        shasum) shasum -a 256 "$file" | awk '{print $1}' ;;
        openssl) openssl dgst -sha256 "$file" | awk '{print $NF}' ;;
    esac
}

verify_checksum() {
    file="$1"
    checksums_file="$2"
    asset_name="$3"

    expected="$(awk -v name="$asset_name" '$2 == name || $2 == "*" name {print $1; exit}' "$checksums_file")"
    if [ -z "$expected" ]; then
        echo "No checksum entry for $asset_name in checksums.txt." >&2
        exit 1
    fi

    actual="$(sha256_of "$file")"
    if [ "$(printf '%s' "$expected" | tr 'A-F' 'a-f')" != "$(printf '%s' "$actual" | tr 'A-F' 'a-f')" ]; then
        echo "Checksum mismatch for $asset_name: expected $expected, got $actual." >&2
        exit 1
    fi
}

resolve_remote_commit() {
    repository_name="$1"
    requested_ref="$2"

    if printf '%s' "$requested_ref" | grep -Eq '^[0-9a-fA-F]{40}$'; then
        printf '%s\n' "$requested_ref" | tr 'A-F' 'a-f'
        return
    fi

    command -v git >/dev/null 2>&1 || {
        echo "Git is required to resolve the latest repository revision." >&2
        exit 1
    }

    remote_url="https://github.com/$repository_name.git"
    resolved="$(
        git ls-remote \
            "$remote_url" \
            "refs/heads/$requested_ref" \
            "refs/tags/$requested_ref^{}" \
            "refs/tags/$requested_ref" |
        awk -v requested="$requested_ref" '
            $2 == "refs/heads/" requested { head = $1 }
            $2 == "refs/tags/" requested "^{}" { peeled = $1 }
            $2 == "refs/tags/" requested { tag = $1 }
            END {
                if (head != "") print head
                else if (peeled != "") print peeled
                else if (tag != "") print tag
            }
        '
    )"

    if [ -z "$resolved" ]; then
        echo "Ref '$requested_ref' was not found in $repository_name." >&2
        exit 1
    fi

    printf '%s\n' "$resolved"
}

is_interactive_terminal() {
    [ -t 1 ] && [ -r /dev/tty ] && [ -w /dev/tty ]
}

read_tty_choice() {
    prompt="$1"
    default_choice="$2"
    if ! is_interactive_terminal; then
        printf '%s\n' "$default_choice"
        return
    fi
    printf '%s' "$prompt" > /dev/tty
    IFS= read -r answer < /dev/tty || answer=""
    answer="$(printf '%s' "$answer" | tr 'a-z' 'A-Z')"
    case "$answer" in A|B|C) printf '%s\n' "$answer" ;; *) printf '%s\n' "$default_choice" ;; esac
}

resolve_root_agents_mode() {
    target_root="$1"
    requested="$2"
    if [ "$requested" != "auto" ]; then
        printf '%s\n' "$requested"
        return
    fi

    if [ -e "$target_root/AGENTS.md" ]; then
        if is_interactive_terminal; then
            cat > /dev/tty <<'EOF'
[learning-flow] Existing AGENTS.md found. Choose integration:
  A. Append the managed agentic-flow and learning-flow pointer now
  B. Preserve it and review overlaps with the agent later (default)
  C. Preserve it and use explicit workflow invocation only
EOF
            choice="$(read_tty_choice 'Choice [B]: ' B)"
            case "$choice" in
                A) printf '%s\n' integrate ;;
                B) printf '%s\n' preserve ;;
                C) printf '%s\n' skip ;;
            esac
        else
            printf '%s\n' preserve
        fi
    else
        if is_interactive_terminal; then
            cat > /dev/tty <<'EOF'
[learning-flow] No root AGENTS.md found. Choose initialization:
  A. Create the lean Pocok-informed root with the balanced preset (default)
  B. Leave it absent for later review or tailoring
  C. Leave it absent and use explicit workflow invocation only
EOF
            choice="$(read_tty_choice 'Choice [A]: ' A)"
            case "$choice" in
                A) printf '%s\n' initialize ;;
                B) printf '%s\n' preserve ;;
                C) printf '%s\n' skip ;;
            esac
        else
            printf '%s\n' initialize
        fi
    fi
}

append_root_pointer() {
    target_file="$1"
    pointer_file="$2"
    if grep -q '<!-- codebase-learning-flow:start -->' "$target_file" 2>/dev/null; then
        log "Root AGENTS.md already links the installed workflow"
        return
    fi
    printf '\n' >> "$target_file"
    cat "$pointer_file" >> "$target_file"
    printf '\n' >> "$target_file"
    log "Connected existing root AGENTS.md to agentic-flow and learning-flow"
}

set_root_integration_state() {
    settings_file="$1"
    resolved_mode="$2"
    [ -f "$settings_file" ] || return 0

    case "$resolved_mode" in
        integrate|initialize) state="linked" ;;
        preserve) state="pending" ;;
        skip) state="explicit-only" ;;
        *) echo "Unsupported root integration mode: $resolved_mode" >&2; exit 1 ;;
    esac

    has_root=0
    grep -q '^Root integration:' "$settings_file" && has_root=1
    settings_tmp="$settings_file.tmp.$$"
    if ! awk -v state="$state" -v has_root="$has_root" '
        /^Root integration:/ { print "Root integration: " state; next }
        { print }
        !has_root && !inserted && /^Agentic setup review:/ {
            print "Root integration: " state
            inserted = 1
        }
        END {
            if (!has_root && !inserted) print "Root integration: " state
        }
    ' "$settings_file" > "$settings_tmp"; then
        rm -f "$settings_tmp"
        exit 1
    fi
    mv "$settings_tmp" "$settings_file"
}

parse_bootstrap_source() {
    user_set_ref="false"
    user_set_release="false"
    while [ "$#" -gt 0 ]; do
        case "$1" in
            --repository)
                [ "$#" -ge 2 ] || { echo "--repository requires a value." >&2; exit 2; }
                REPOSITORY="$2"
                shift 2
                ;;
            --ref)
                [ "$#" -ge 2 ] || { echo "--ref requires a value." >&2; exit 2; }
                REF="$2"
                user_set_ref="true"
                shift 2
                ;;
            --release)
                [ "$#" -ge 2 ] || { echo "--release requires a value." >&2; exit 2; }
                RELEASE_TAG="$2"
                user_set_release="true"
                shift 2
                ;;
            --package-file)
                [ "$#" -ge 2 ] || { echo "--package-file requires a value." >&2; exit 2; }
                PACKAGE_FILE="$2"
                CODEBASE_LEARNING_FLOW_SKIP_SELF_REFRESH=1
                shift 2
                ;;
            -h|--help)
                usage
                exit 0
                ;;
            *) shift ;;
        esac
    done

    if [ "$user_set_ref" = "true" ] && [ "$user_set_release" = "true" ]; then
        echo "--ref and --release are mutually exclusive. Use --release for a pinned packaged release, or --ref for a development checkout." >&2
        exit 2
    fi

    case "$RELEASE_TAG" in
        [Ll][Aa][Tt][Ee][Ss][Tt])
            echo "--release latest is not supported. Pin an exact published tag, e.g. --release v0.9.0. Look up the current tags on the repository's Releases page." >&2
            exit 2
            ;;
    esac

    if [ -n "$RELEASE_TAG" ]; then
        REF="$RELEASE_TAG"
    fi
}

read_profile_file() {
    profile_file="$1"
    [ -f "$profile_file" ] || return 0
    sed -n '1{s/[[:space:]]//g;p;}' "$profile_file" | tr 'A-Z' 'a-z'
}

normalize_extension_list() {
    normalized="$(printf '%s\n' "$1" | tr ',' '\n' | sed 's/^[[:space:]]*//;s/[[:space:]]*$//' | tr 'A-Z' 'a-z' | sort -u)"
    [ -n "$normalized" ] || { echo "Extension list must contain at least one name." >&2; return 1; }
    while IFS= read -r extension_name; do
        case "$extension_name" in
            ''|.|..|*[!a-z0-9._-]*) echo "Invalid extension name: $extension_name" >&2; return 1 ;;
        esac
    done <<EOF
$normalized
EOF
    printf '%s\n' "$normalized" | paste -sd, -
}

installed_extension_set() {
    learning_root="$1"
    extensions_root="$learning_root/.extensions"
    if [ -d "$extensions_root" ]; then
        discovered=""
        for extension_dir in "$extensions_root"/*; do
            [ -d "$extension_dir" ] || continue
            extension_name="$(basename "$extension_dir")"
            [ -z "$discovered" ] || discovered="$discovered,"
            discovered="$discovered$extension_name"
        done
        if [ -n "$discovered" ]; then normalize_extension_list "$discovered"; return; fi
    fi
    legacy_extension="$(read_profile_file "$learning_root/.extension-name")"
    [ -z "$legacy_extension" ] || normalize_extension_list "$legacy_extension"
}

extension_names() {
    [ -n "$1" ] || return 0
    printf '%s\n' "$1" | tr ',' '\n'
}

validate_extension_set() {
    extension_set="$1"
    known_extensions="$2"
    while IFS= read -r extension_name; do
        [ -n "$extension_name" ] || continue
        case ",$known_extensions," in
            *",$extension_name,"*) ;;
            *) echo "Unknown extension '$extension_name'. Known extensions: ${known_extensions:-none}." >&2; return 1 ;;
        esac
    done <<EOF
$(extension_names "$extension_set")
EOF
}

has_content() {
    directory="$1"
    [ -d "$directory" ] && [ -n "$(find "$directory" -mindepth 1 -maxdepth 1 -print -quit 2>/dev/null || true)" ]
}

copy_missing_tree() {
    source_root="$1"
    target_root="$2"

    mkdir -p "$target_root"
    find "$source_root" -type d | while IFS= read -r source_dir; do
        relative="${source_dir#"$source_root"}"
        mkdir -p "$target_root$relative"
    done

    find "$source_root" -type f | while IFS= read -r source_file; do
        relative="${source_file#"$source_root"/}"
        target_file="$target_root/$relative"
        mkdir -p "$(dirname "$target_file")"
        if [ ! -e "$target_file" ]; then
            cp "$source_file" "$target_file"
        fi
    done
}

copy_managed_files() {
    source_root="$1"
    target_root="$2"
    manifest="$3"
    copied=0

    while IFS= read -r relative || [ -n "$relative" ]; do
        case "$relative" in
            ''|'#'*) continue ;;
            /*|..|../*|*/../*|*/..)
                echo "Unsafe path in managed-files manifest: $relative" >&2
                exit 1
                ;;
        esac

        source_file="$source_root/$relative"
        target_file="$target_root/$relative"
        [ -f "$source_file" ] || {
            echo "Managed source file is missing: $relative" >&2
            exit 1
        }
        [ ! -d "$target_file" ] || {
            echo "Managed target path is a directory, expected a file: $relative" >&2
            exit 1
        }
        mkdir -p "$(dirname "$target_file")"
        cp "$source_file" "$target_file"
        copied=$((copied + 1))
    done < "$manifest"

    log "Updated $copied managed files in $(basename "$target_root")"
}

# Shared manifest walker for the two non-overwriting copies: framework files in
# merge mode, and repository-authored seeds in every mode.
copy_manifest_files_if_missing() {
    source_root="$1"
    target_root="$2"
    manifest="$3"
    kind="$4"
    copied=0
    preserved=0

    while IFS= read -r relative || [ -n "$relative" ]; do
        case "$relative" in
            ''|'#'*) continue ;;
            /*|..|../*|*/../*|*/..)
                echo "Unsafe path in $kind manifest: $relative" >&2
                exit 1
                ;;
        esac

        source_file="$source_root/$relative"
        target_file="$target_root/$relative"
        [ -f "$source_file" ] || {
            echo "Manifest source file is missing: $relative" >&2
            exit 1
        }
        [ ! -d "$target_file" ] || {
            echo "Manifest target path is a directory, expected a file: $relative" >&2
            exit 1
        }
        mkdir -p "$(dirname "$target_file")"
        if [ -e "$target_file" ]; then
            preserved=$((preserved + 1))
        else
            cp "$source_file" "$target_file"
            copied=$((copied + 1))
        fi
    done < "$manifest"

    log "Added $copied and preserved $preserved $kind files in $(basename "$target_root")"
}

# Global scope installs only what the managed manifest declares: the framework
# owns every file at the global root, so repository-authored seeds must not
# follow the payload there.
install_managed_component() {
    component_name="$1"
    source_root="$2"
    target_root="$3"
    managed_files="$4"
    previous_manifest="$5"

    if [ "$MODE" = "replace" ] && [ -e "$target_root" ]; then
        log "Removing existing $component_name directory"
        rm -rf "$target_root"
    fi
    mkdir -p "$target_root"

    if [ "$MODE" = "merge" ]; then
        log "Merging missing $component_name files"
        copy_manifest_files_if_missing "$source_root" "$target_root" "$managed_files" "managed"
    else
        if [ "$MODE" = "update" ]; then
            remove_retired_managed_files "$target_root" "$previous_manifest" "$managed_files"
        fi
        log "Installing $component_name"
        copy_managed_files "$source_root" "$target_root" "$managed_files"
    fi
}

remove_retired_managed_files() {
    target_root="$1"
    previous_manifest="$2"
    current_manifest="$3"
    [ -f "$previous_manifest" ] || return 0

    current_entries="$(sed '/^[[:space:]]*$/d; /^[[:space:]]*#/d' "$current_manifest")"
    removed=0
    while IFS= read -r relative || [ -n "$relative" ]; do
        case "$relative" in
            ''|'#'*) continue ;;
            /*|..|../*|*/../*|*/..)
                echo "Unsafe path in previous managed-files manifest: $relative" >&2
                exit 1
                ;;
        esac
        if printf '%s\n' "$current_entries" | grep -Fqx "$relative"; then
            continue
        fi

        target_file="$target_root/$relative"
        [ ! -d "$target_file" ] || {
            echo "Retired managed target is a directory, expected a file: $relative" >&2
            exit 1
        }
        [ -f "$target_file" ] || continue
        rm -f "$target_file"
        removed=$((removed + 1))

        parent="$(dirname "$target_file")"
        while [ "$parent" != "$target_root" ]; do
            case "$parent" in "$target_root"/*) ;; *) break ;; esac
            rmdir "$parent" 2>/dev/null || break
            parent="$(dirname "$parent")"
        done
    done < "$previous_manifest"

    [ "$removed" -eq 0 ] || log "Removed $removed retired managed files from $(basename "$target_root")"
}

skill_names_from_manifest() {
    manifest="$1"
    [ -f "$manifest" ] || return 0
    while IFS= read -r name || [ -n "$name" ]; do
        case "$name" in
            ''|'#'*) continue ;;
            *[!A-Za-z0-9._-]*)
                echo "Unsafe skill name in managed-skills manifest: $name" >&2
                exit 1
                ;;
        esac
        printf '%s\n' "$name"
    done < "$manifest"
}

remove_skills_from_manifest() {
    manifest="$1"
    target_skills="$2"
    [ -f "$manifest" ] || return 0

    while IFS= read -r skill_name; do
        [ -n "$skill_name" ] || continue
        target_skill="$target_skills/$skill_name"
        if [ -e "$target_skill" ]; then
            rm -rf "$target_skill"
            log "Removed managed skill '$skill_name'"
        fi
    done <<EOF
$(skill_names_from_manifest "$manifest")
EOF
}

install_component() {
    component_name="$1"
    source_root="$2"
    target_root="$3"
    managed_files="$4"

    if [ "$MODE" = "replace" ] && [ -e "$target_root" ]; then
        log "Removing existing $component_name directory"
        rm -rf "$target_root"
    fi

    if [ "$MODE" = "merge" ] && [ -d "$target_root" ]; then
        log "Merging missing $component_name files"
        copy_missing_tree "$source_root" "$target_root"
    elif [ "$MODE" = "update" ]; then
        remove_retired_managed_files "$target_root" "$target_root/.managed-files" "$managed_files"
        log "Adding missing $component_name files"
        copy_missing_tree "$source_root" "$target_root"
        log "Updating framework-owned $component_name files"
        copy_managed_files "$source_root" "$target_root" "$managed_files"
    else
        log "Installing $component_name"
        mkdir -p "$target_root"
        cp -R "$source_root"/. "$target_root"/
    fi
}

install_extension_overlay() {
    # Unlike install_component, this never removes target_root: it always
    # runs after the profile is already installed into the same target_root
    # and must only add or refresh the extension's own files.
    component_name="$1"
    source_root="$2"
    target_root="$3"
    managed_files="$4"

    if [ "$MODE" = "merge" ]; then
        log "Merging missing $component_name files"
        copy_missing_tree "$source_root" "$target_root"
    else
        relative_manifest="${managed_files#"$source_root"/}"
        previous_manifest="$target_root/$relative_manifest"
        remove_retired_managed_files "$target_root" "$previous_manifest" "$managed_files"
        log "Adding missing $component_name files"
        copy_missing_tree "$source_root" "$target_root"
        log "Updating framework-owned $component_name files"
        copy_managed_files "$source_root" "$target_root" "$managed_files"
    fi
}

install_skills_from_manifest() {
    source_skills="$1"
    manifest="$2"
    target_skills="$3"

    while IFS= read -r skill_name; do
        [ -n "$skill_name" ] || continue
        source_skill="$source_skills/$skill_name"
        target_skill="$target_skills/$skill_name"
        [ -d "$source_skill" ] || {
            echo "Managed skill source is missing: $skill_name" >&2
            exit 1
        }

        if [ -e "$target_skill" ]; then
            if [ "$MODE" = "merge" ]; then
                log "Existing skill '$skill_name' preserved"
                continue
            fi
            rm -rf "$target_skill"
        fi

        cp -R "$source_skill" "$target_skill"
        log "Installed skill '$skill_name'"
    done <<EOF
$(skill_names_from_manifest "$manifest")
EOF
}

parse_bootstrap_source "$@"
[ -n "$PACKAGE_FILE" ] || require_download_tool

case "$REPOSITORY" in
    __GITHUB_OWNER__/*)
        echo "Replace __GITHUB_OWNER__ in the installer or pass --repository owner/codebase-learning-flow." >&2
        exit 2
        ;;
esac

if [ "${CODEBASE_LEARNING_FLOW_SKIP_SELF_REFRESH:-0}" != "1" ]; then
    bootstrap_root="$(mktemp -d 2>/dev/null || mktemp -d -t codebase-learning-flow-bootstrap)"
    bootstrap_script="$bootstrap_root/install.sh"
    cleanup_bootstrap() { rm -rf "$bootstrap_root"; }
    trap cleanup_bootstrap EXIT HUP INT TERM

    resolved_bootstrap_commit="$(resolve_remote_commit "$REPOSITORY" "$REF")"
    nonce="$(date +%s)"
    bootstrap_url="https://raw.githubusercontent.com/$REPOSITORY/$resolved_bootstrap_commit/scripts/install.sh?nocache=$nonce"

    log "Refreshing installer from commit $resolved_bootstrap_commit"
    download_file "$bootstrap_url" "$bootstrap_script"

    set +e
    if [ -n "$RELEASE_TAG" ]; then
        # "$@" already carries the original --release flag; forwarding --ref
        # here too would make the re-exec look like it received both, which
        # the child's own mutual-exclusion check would reject.
        CODEBASE_LEARNING_FLOW_SKIP_SELF_REFRESH=1 \
            sh "$bootstrap_script" "$@" --repository "$REPOSITORY"
    else
        CODEBASE_LEARNING_FLOW_SKIP_SELF_REFRESH=1 \
            sh "$bootstrap_script" "$@" --repository "$REPOSITORY" --ref "$resolved_bootstrap_commit"
    fi
    status=$?
    set -e

    rm -rf "$bootstrap_root"
    trap - EXIT HUP INT TERM
    exit "$status"
fi

while [ "$#" -gt 0 ]; do
    case "$1" in
        --target)
            require_value "$1" "$#"
            TARGET_PATH="$2"
            USER_SET_TARGET="true"
            shift 2
            ;;
        --repository)
            require_value "$1" "$#"
            REPOSITORY="$2"
            shift 2
            ;;
        --ref)
            require_value "$1" "$#"
            REF="$2"
            shift 2
            ;;
        --release)
            require_value "$1" "$#"
            RELEASE_TAG="$2"
            shift 2
            ;;
        --package-file)
            require_value "$1" "$#"
            PACKAGE_FILE="$2"
            shift 2
            ;;
        --profile)
            require_value "$1" "$#"
            PROFILE="$(printf '%s' "$2" | tr 'A-Z' 'a-z')"
            shift 2
            ;;
        --extension)
            require_value "$1" "$#"
            EXTENSION="$(printf '%s' "$2" | tr 'A-Z' 'a-z')"
            shift 2
            ;;
        --mode)
            require_value "$1" "$#"
            MODE="$(printf '%s' "$2" | tr 'A-Z' 'a-z')"
            shift 2
            ;;
        --scope)
            require_value "$1" "$#"
            SCOPE="$(printf '%s' "$2" | tr 'A-Z' 'a-z')"
            shift 2
            ;;
        --root-agents)
            require_value "$1" "$#"
            ROOT_AGENTS_MODE="$(printf '%s' "$2" | tr 'A-Z' 'a-z')"
            shift 2
            ;;
        --skip-root-agents)
            SKIP_ROOT_AGENTS="true"
            ROOT_AGENTS_MODE="skip"
            shift
            ;;
        --skip-skills)
            SKIP_SKILLS="true"
            shift
            ;;
        --vault-init)
            VAULT_INIT="true"
            shift
            ;;
        --vault-register)
            VAULT_REGISTER="true"
            VAULT_INIT="true"
            shift
            ;;
        --vault-path)
            require_value "$1" "$#"
            VAULT_PATH="$2"
            shift 2
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        *)
            echo "Unknown option: $1" >&2
            usage >&2
            exit 2
            ;;
    esac
done

case "$MODE" in fail|merge|update|replace) ;; *) echo "Invalid mode: $MODE" >&2; exit 2 ;; esac
case "$SCOPE" in repository|global|linked) ;; *) echo "Invalid scope: $SCOPE" >&2; exit 2 ;; esac
case "$PROFILE" in auto|minimal|full) ;; *) echo "Invalid profile: $PROFILE" >&2; exit 2 ;; esac
case "$EXTENSION" in
    auto|none) ;;
    *) EXTENSION="$(normalize_extension_list "$EXTENSION")" || exit 2 ;;
esac
case "$ROOT_AGENTS_MODE" in auto|integrate|initialize|preserve|skip) ;; *) echo "Invalid root agents mode: $ROOT_AGENTS_MODE" >&2; exit 2 ;; esac
[ "$VAULT_REGISTER" != "true" ] || [ "$SCOPE" = "linked" ] || {
    echo "--vault-register requires --scope linked so framework files remain owned by the global installation." >&2
    exit 2
}
[ -z "$VAULT_PATH" ] || [ "$VAULT_INIT" = "true" ] || {
    echo "--vault-path requires --vault-init or --vault-register." >&2
    exit 2
}

command -v unzip >/dev/null 2>&1 || { echo "The installer requires unzip." >&2; exit 1; }

GLOBAL_ROOT="$(resolve_global_root)"
if [ "$SCOPE" = "global" ] && [ "$USER_SET_TARGET" = "false" ]; then
    TARGET_PATH="$GLOBAL_ROOT"
fi

if [ -d "$TARGET_PATH" ]; then TARGET_PATH="$(cd "$TARGET_PATH" && pwd)"; fi
TARGET_AGENTIC="$TARGET_PATH/agentic-flow"
TARGET_LEARNING="$TARGET_PATH/learning-flow"
if [ "$SCOPE" = "global" ]; then
    # The global root is itself the .agents directory host agents already scan,
    # so managed skills belong directly beneath it rather than one level deeper.
    GLOBAL_ROOT="$TARGET_PATH"
    TARGET_SKILLS="$TARGET_PATH/skills"
else
    TARGET_SKILLS="$TARGET_PATH/.agents/skills"
fi
GLOBAL_LEARNING="$GLOBAL_ROOT/learning-flow"
GLOBAL_MARKER="$GLOBAL_LEARNING/.install-scope"

INSTALLED_SCOPE="$(read_marker_field "$TARGET_LEARNING/.install-scope" scope)"
case "$INSTALLED_SCOPE" in ''|repository|global|linked) ;; *) echo "Invalid installed scope marker: $INSTALLED_SCOPE" >&2; exit 1 ;; esac
if [ -z "$INSTALLED_SCOPE" ] && has_content "$TARGET_LEARNING"; then
    # Installations from before scopes existed are repository-scoped.
    INSTALLED_SCOPE="repository"
fi

if [ -n "$INSTALLED_SCOPE" ] && [ "$INSTALLED_SCOPE" != "$SCOPE" ]; then
    case "$INSTALLED_SCOPE/$SCOPE" in
        repository/linked)
            case "$MODE" in
                update|replace) log "Converting repository-scoped installation to linked; framework files move to $GLOBAL_ROOT" ;;
                *) echo "Scope change repository -> linked is not supported in mode '$MODE'. Use update or replace." >&2; exit 1 ;;
            esac
            ;;
        linked/repository)
            if [ -L "$TARGET_AGENTIC" ] || [ -L "$TARGET_LEARNING" ] || [ -L "$TARGET_PATH/.local" ] || has_learning_vault_registration "$TARGET_PATH"; then
                echo "This linked installation uses LearningVault directory links. Run register-vault.sh unregister --restore before converting it to repository scope." >&2
                exit 1
            fi
            case "$MODE" in
                merge|update|replace) log "Converting linked installation to a self-contained repository installation" ;;
                *) echo "Scope change linked -> repository is not supported in mode '$MODE'. Use merge, update, or replace." >&2; exit 1 ;;
            esac
            ;;
        *)
            echo "$TARGET_PATH holds a '$INSTALLED_SCOPE' installation and cannot be reused as '$SCOPE'." >&2
            exit 1
            ;;
    esac
fi

GLOBAL_VERSION=""
GLOBAL_PROFILE=""
GLOBAL_EXTENSION=""
if [ "$(read_marker_field "$GLOBAL_MARKER" scope)" = "global" ]; then
    GLOBAL_VERSION="$(read_marker_field "$GLOBAL_MARKER" version)"
    GLOBAL_PROFILE="$(read_profile_file "$GLOBAL_LEARNING/.template-profile")"
    GLOBAL_EXTENSION="$(installed_extension_set "$GLOBAL_LEARNING")"
    [ -n "$GLOBAL_EXTENSION" ] || GLOBAL_EXTENSION="none"
elif [ "$SCOPE" = "linked" ]; then
    echo "--scope linked requires a global installation at $GLOBAL_ROOT. Run the installer once with --scope global first." >&2
    exit 1
fi

if [ "$SCOPE" = "linked" ]; then
    if [ -z "$GLOBAL_PROFILE" ]; then
        echo "The global installation at $GLOBAL_ROOT is missing its profile marker. Reinstall it with --scope global." >&2
        exit 1
    fi
    # The global installation owns the routing contract. A linked repository
    # only adds its own state, so it cannot select a different profile or
    # extension than the instructions it will actually read.
    if [ "$PROFILE" != "auto" ] && [ "$PROFILE" != "$GLOBAL_PROFILE" ]; then
        echo "The global installation uses the '$GLOBAL_PROFILE' profile. A linked repository cannot select '$PROFILE'; change the global installation instead." >&2
        exit 1
    fi
    PROFILE="$GLOBAL_PROFILE"
    if [ "$EXTENSION" != "auto" ] && [ "$EXTENSION" != "$GLOBAL_EXTENSION" ]; then
        echo "The global installation uses extensions '$GLOBAL_EXTENSION'. A linked repository cannot select '$EXTENSION'; change the global installation instead." >&2
        exit 1
    fi
    EXTENSION="$GLOBAL_EXTENSION"
elif [ "$INSTALLED_SCOPE" = "linked" ]; then
    # A linked repository carries no profile or extension marker of its own, so
    # converting it back to self-contained inherits what the global
    # installation was providing rather than the fresh-install defaults.
    if [ "$PROFILE" = "auto" ] && [ -n "$GLOBAL_PROFILE" ]; then
        PROFILE="$GLOBAL_PROFILE"
    fi
    if [ "$EXTENSION" = "auto" ] && [ -n "$GLOBAL_EXTENSION" ]; then
        EXTENSION="$GLOBAL_EXTENSION"
    fi
fi

INSTALLED_PROFILE="$(read_profile_file "$TARGET_LEARNING/.template-profile")"
case "$INSTALLED_PROFILE" in ''|minimal|full) ;; *) echo "Invalid installed profile marker: $INSTALLED_PROFILE" >&2; exit 1 ;; esac
# A linked repository never carries .template-profile: the global installation
# owns the profile, so the legacy "content but no marker means full" fallback
# would misread it.
if [ -z "$INSTALLED_PROFILE" ] && [ "$INSTALLED_SCOPE" != "linked" ] && has_content "$TARGET_LEARNING"; then
    INSTALLED_PROFILE="full"
fi

if [ "$PROFILE" = "auto" ]; then
    if [ -n "$INSTALLED_PROFILE" ]; then SELECTED_PROFILE="$INSTALLED_PROFILE"; else SELECTED_PROFILE="minimal"; fi
else
    SELECTED_PROFILE="$PROFILE"
fi

if [ -n "$INSTALLED_PROFILE" ] && [ "$INSTALLED_PROFILE" != "$SELECTED_PROFILE" ]; then
    if [ "$MODE" = "update" ] && [ "$INSTALLED_PROFILE" = "minimal" ] && [ "$SELECTED_PROFILE" = "full" ]; then
        log "Upgrading learning profile from minimal to full"
    elif [ "$MODE" = "replace" ]; then
        log "Replacing learning profile $INSTALLED_PROFILE with $SELECTED_PROFILE"
    else
        echo "Profile change $INSTALLED_PROFILE -> $SELECTED_PROFILE is not supported in mode '$MODE'. Use update for minimal -> full, or replace for a destructive switch." >&2
        exit 1
    fi
fi

# Extensions are an additive dimension orthogonal to profile (e.g. --extension
# regulatory), tracked by a marker file the same way profile is.
INSTALLED_EXTENSIONS="$(installed_extension_set "$TARGET_LEARNING")"
if [ "$EXTENSION" = "auto" ]; then
    SELECTED_EXTENSIONS="$INSTALLED_EXTENSIONS"
elif [ "$EXTENSION" = "none" ]; then
    SELECTED_EXTENSIONS=""
else
    SELECTED_EXTENSIONS="$EXTENSION"
fi

TEMP_ROOT="$(mktemp -d 2>/dev/null || mktemp -d -t codebase-learning-flow)"
cleanup() { rm -rf "$TEMP_ROOT"; }
trap cleanup EXIT HUP INT TERM

EXTRACT_PATH="$TEMP_ROOT/extract"
NONCE="$(date +%s)"
mkdir -p "$EXTRACT_PATH"

if [ -n "$PACKAGE_FILE" ]; then
    # Internal/CI hook: install directly from an already-built local release
    # package without touching the network. Never advertised in --help.
    [ -f "$PACKAGE_FILE" ] || { echo "Package file not found: $PACKAGE_FILE" >&2; exit 1; }
    ARCHIVE_PATH="$PACKAGE_FILE"
    log "Installing from local package $PACKAGE_FILE"
elif [ -n "$RELEASE_TAG" ]; then
    require_checksum_tool
    PACKAGE_NAME="codebase-learning-flow-$RELEASE_TAG.zip"
    ASSET_BASE="https://github.com/$REPOSITORY/releases/download/$RELEASE_TAG"
    ARCHIVE_PATH="$TEMP_ROOT/$PACKAGE_NAME"
    CHECKSUMS_PATH="$TEMP_ROOT/checksums.txt"

    log "Downloading packaged release $RELEASE_TAG of $REPOSITORY"
    download_file "$ASSET_BASE/checksums.txt?nocache=$NONCE" "$CHECKSUMS_PATH"
    download_file "$ASSET_BASE/$PACKAGE_NAME?nocache=$NONCE" "$ARCHIVE_PATH"
    verify_checksum "$ARCHIVE_PATH" "$CHECKSUMS_PATH" "$PACKAGE_NAME"
    log "Checksum verified for $PACKAGE_NAME"
else
    RESOLVED_COMMIT="$(resolve_remote_commit "$REPOSITORY" "$REF")"
    ARCHIVE_PATH="$TEMP_ROOT/source.zip"
    ARCHIVE_URL="https://github.com/$REPOSITORY/archive/$RESOLVED_COMMIT.zip?nocache=$NONCE"
    log "Downloading $REPOSITORY at commit $RESOLVED_COMMIT"
    download_file "$ARCHIVE_URL" "$ARCHIVE_PATH"
fi

log "Extracting template"
unzip -q "$ARCHIVE_PATH" -d "$EXTRACT_PATH"

ARCHIVE_ROOT="$(find "$EXTRACT_PATH" -mindepth 1 -maxdepth 1 -type d | head -n 1)"

if [ -n "$RELEASE_TAG" ] && [ -f "$ARCHIVE_ROOT/VERSION" ]; then
    PACKAGE_VERSION="$(tr -d '[:space:]' < "$ARCHIVE_ROOT/VERSION")"
    if [ "$PACKAGE_VERSION" != "$RELEASE_TAG" ]; then
        echo "Package VERSION ($PACKAGE_VERSION) does not match requested release ($RELEASE_TAG)." >&2
        exit 1
    fi
elif [ -n "$PACKAGE_FILE" ] && [ -z "$RELEASE_TAG" ] && [ -f "$ARCHIVE_ROOT/VERSION" ]; then
    RELEASE_TAG="$(tr -d '[:space:]' < "$ARCHIVE_ROOT/VERSION")"
fi
SOURCE_COMMON="$ARCHIVE_ROOT/sample/common"
SOURCE_AGENTIC="$SOURCE_COMMON/agentic-flow"
SOURCE_COMMON_SKILLS="$SOURCE_COMMON/.agents/skills"
SOURCE_AGENTIC_MANAGED_FILES="$SOURCE_AGENTIC/.managed-files"
SOURCE_AGENTIC_MANAGED_SKILLS="$SOURCE_AGENTIC/.managed-skills"
SOURCE_LOCAL_HISTORY="$SOURCE_COMMON/local/learning-history.md"
SOURCE_PROFILE="$ARCHIVE_ROOT/sample/profiles/$SELECTED_PROFILE"
SOURCE_LEARNING="$SOURCE_PROFILE/learning-flow"
SOURCE_PROFILE_SKILLS="$SOURCE_PROFILE/.agents/skills"
SOURCE_LEARNING_MANAGED_FILES="$SOURCE_LEARNING/.managed-files"
SOURCE_LEARNING_MANAGED_SKILLS="$SOURCE_LEARNING/.managed-skills"
SOURCE_AGENTIC_REPOSITORY_FILES="$SOURCE_AGENTIC/.repository-files"
SOURCE_LEARNING_REPOSITORY_FILES="$SOURCE_LEARNING/.repository-files"
SOURCE_ROOT_AGENTS="$ARCHIVE_ROOT/sample/root/AGENTS.md"
SOURCE_ROOT_POINTER="$ARCHIVE_ROOT/sample/root/AGENTS.pointer.md"
SOURCE_VAULT="$ARCHIVE_ROOT/sample/vault"
SOURCE_VAULT_POWERSHELL="$ARCHIVE_ROOT/scripts/register-vault.ps1"
SOURCE_VAULT_SHELL="$ARCHIVE_ROOT/scripts/register-vault.sh"

for required in "$SOURCE_AGENTIC" "$SOURCE_LEARNING"; do
    [ -d "$required" ] || { echo "Required framework directory is missing: $required" >&2; exit 1; }
done
for required in "$SOURCE_AGENTIC_MANAGED_FILES" "$SOURCE_AGENTIC_MANAGED_SKILLS" "$SOURCE_LEARNING_MANAGED_FILES" "$SOURCE_LEARNING_MANAGED_SKILLS" "$SOURCE_AGENTIC_REPOSITORY_FILES" "$SOURCE_LEARNING_REPOSITORY_FILES" "$SOURCE_LOCAL_HISTORY"; do
    [ -f "$required" ] || { echo "Required framework manifest is missing: $required" >&2; exit 1; }
done
if [ "$VAULT_INIT" = "true" ]; then
    for required in "$SOURCE_VAULT/README.md" "$SOURCE_VAULT/AGENTS.md" "$SOURCE_VAULT/.gitignore" "$SOURCE_VAULT_POWERSHELL" "$SOURCE_VAULT_SHELL"; do
        [ -f "$required" ] || { echo "Required LearningVault file is missing: $required" >&2; exit 1; }
    done
fi
if [ "$SCOPE" = "global" ]; then
    SKIP_ROOT_AGENTS="true"
    ROOT_AGENTS_MODE="skip"
fi
if [ "$SKIP_SKILLS" != "true" ] && [ "$SCOPE" != "linked" ]; then
    [ -d "$SOURCE_COMMON_SKILLS" ] || { echo "Common skill directory is missing." >&2; exit 1; }
    if has_content "$SOURCE_LEARNING_MANAGED_SKILLS"; then
        [ -d "$SOURCE_PROFILE_SKILLS" ] || { echo "Profile skill directory is missing." >&2; exit 1; }
    fi
fi
KNOWN_EXTENSIONS=""
for extension_dir in "$ARCHIVE_ROOT/sample/extensions"/*; do
    [ -d "$extension_dir" ] || continue
    extension_name="$(basename "$extension_dir")"
    [ -z "$KNOWN_EXTENSIONS" ] || KNOWN_EXTENSIONS="$KNOWN_EXTENSIONS,"
    KNOWN_EXTENSIONS="$KNOWN_EXTENSIONS$extension_name"
done
KNOWN_EXTENSIONS="$(normalize_extension_list "$KNOWN_EXTENSIONS")"
validate_extension_set "$KNOWN_EXTENSIONS" "$KNOWN_EXTENSIONS" || exit 1
validate_extension_set "$INSTALLED_EXTENSIONS" "$KNOWN_EXTENSIONS" || exit 1
validate_extension_set "$SELECTED_EXTENSIONS" "$KNOWN_EXTENSIONS" || exit 1

for installed_extension in $(extension_names "$INSTALLED_EXTENSIONS"); do
    case ",$SELECTED_EXTENSIONS," in
        *",$installed_extension,"*) ;;
        *)
            case "$MODE" in
                update|replace) log "Removing $installed_extension extension" ;;
                *) echo "Removing extension '$installed_extension' is not supported in mode '$MODE'. Use update or replace." >&2; exit 1 ;;
            esac
            ;;
    esac
done

if [ "$MODE" = "update" ] && [ ! -d "$TARGET_LEARNING" ]; then
    echo "$TARGET_LEARNING does not exist. Use --mode fail or --mode merge for a new installation." >&2
    exit 1
fi

for extension_name in $(extension_names "$SELECTED_EXTENSIONS"); do
    extension_root="$ARCHIVE_ROOT/sample/extensions/$extension_name"
    extension_learning="$extension_root/learning-flow"
    extension_manifest="$extension_learning/.extensions/$extension_name/managed-files"
    extension_skills_manifest="$extension_learning/.extensions/$extension_name/managed-skills"
    [ -d "$extension_learning" ] || { echo "Required extension directory is missing: $extension_learning" >&2; exit 1; }
    for required in "$extension_manifest" "$extension_skills_manifest"; do
        [ -f "$required" ] || { echo "Required extension manifest is missing: $required" >&2; exit 1; }
    done
    if [ "$SKIP_SKILLS" != "true" ]; then
        extension_skills="$extension_root/.agents/skills"
        if [ -s "$extension_skills_manifest" ]; then
            [ -d "$extension_skills" ] || { echo "Extension skill directory is missing: $extension_skills" >&2; exit 1; }
        fi
    fi
done

if [ "$MODE" = "fail" ]; then
    if has_content "$TARGET_AGENTIC" || has_content "$TARGET_LEARNING"; then
        echo "agentic-flow or learning-flow already contains files. Use --mode merge, --mode update, or --mode replace." >&2
        exit 1
    fi

    if [ "$SKIP_SKILLS" != "true" ] && [ "$SCOPE" != "linked" ]; then
        conflicts=""
        for manifest in "$SOURCE_AGENTIC_MANAGED_SKILLS" "$SOURCE_LEARNING_MANAGED_SKILLS"; do
            while IFS= read -r skill_name || [ -n "$skill_name" ]; do
                case "$skill_name" in ''|'#'*) continue ;; esac
                if [ -e "$TARGET_SKILLS/$skill_name" ]; then
                    if [ -z "$conflicts" ]; then conflicts="$skill_name"; else conflicts="$conflicts, $skill_name"; fi
                fi
            done < "$manifest"
        done
        for extension_name in $(extension_names "$SELECTED_EXTENSIONS"); do
            extension_root="$ARCHIVE_ROOT/sample/extensions/$extension_name"
            while IFS= read -r skill_name || [ -n "$skill_name" ]; do
                case "$skill_name" in ''|'#'*) continue ;; esac
                if [ -e "$TARGET_SKILLS/$skill_name" ]; then
                    if [ -z "$conflicts" ]; then conflicts="$skill_name"; else conflicts="$conflicts, $skill_name"; fi
                fi
            done < "$extension_root/learning-flow/.extensions/$extension_name/managed-skills"
        done
        [ -z "$conflicts" ] || {
            echo "Managed skill folders already exist: $conflicts. Use merge, update, replace, or --skip-skills." >&2
            exit 1
        }
    fi
fi

mkdir -p "$TARGET_PATH"
TARGET_PATH="$(cd "$TARGET_PATH" && pwd)"
TARGET_AGENTIC="$TARGET_PATH/agentic-flow"
TARGET_LEARNING="$TARGET_PATH/learning-flow"
if [ "$SCOPE" = "global" ]; then
    GLOBAL_ROOT="$TARGET_PATH"
    GLOBAL_LEARNING="$GLOBAL_ROOT/learning-flow"
    GLOBAL_MARKER="$GLOBAL_LEARNING/.install-scope"
    TARGET_SKILLS="$TARGET_PATH/skills"
else
    TARGET_SKILLS="$TARGET_PATH/.agents/skills"
fi

if [ "$SKIP_SKILLS" != "true" ] && [ "$SCOPE" != "linked" ] && { [ "$MODE" = "update" ] || [ "$MODE" = "replace" ]; }; then
    remove_skills_from_manifest "$TARGET_LEARNING/.extension-managed-skills" "$TARGET_SKILLS"
    for extension_name in $(extension_names "$INSTALLED_EXTENSIONS"); do
        remove_skills_from_manifest "$TARGET_LEARNING/.extensions/$extension_name/managed-skills" "$TARGET_SKILLS"
    done
fi

if [ "$SCOPE" = "linked" ]; then
    # A linked repository owns only the files it authors. Everything the
    # framework owns is read from the global root, so the seeds are copied
    # without overwriting in every mode: there is no framework content here
    # for update or replace to refresh.
    if [ "$INSTALLED_SCOPE" = "repository" ]; then
        if [ "$SKIP_SKILLS" != "true" ]; then
            remove_skills_from_manifest "$TARGET_LEARNING/.extension-managed-skills" "$TARGET_SKILLS"
            for extension_name in $(extension_names "$INSTALLED_EXTENSIONS"); do
                remove_skills_from_manifest "$TARGET_LEARNING/.extensions/$extension_name/managed-skills" "$TARGET_SKILLS"
            done
        fi
        for extension_name in $(extension_names "$INSTALLED_EXTENSIONS"); do
            remove_retired_managed_files "$TARGET_LEARNING" "$TARGET_LEARNING/.extensions/$extension_name/managed-files" /dev/null
        done
        remove_retired_managed_files "$TARGET_LEARNING" "$TARGET_LEARNING/.extension-managed-files" /dev/null
        rm -f "$TARGET_LEARNING/.extension-managed-skills" "$TARGET_LEARNING/.extension-name"
        remove_retired_managed_files "$TARGET_AGENTIC" "$TARGET_AGENTIC/.managed-files" /dev/null
        remove_retired_managed_files "$TARGET_LEARNING" "$TARGET_LEARNING/.managed-files" /dev/null
        log "Removed repository-scoped framework files now owned by $GLOBAL_ROOT"
    fi
    log "Installing repository learning state"
    copy_manifest_files_if_missing "$SOURCE_AGENTIC" "$TARGET_AGENTIC" "$SOURCE_AGENTIC_REPOSITORY_FILES" "repository"
    copy_manifest_files_if_missing "$SOURCE_LEARNING" "$TARGET_LEARNING" "$SOURCE_LEARNING_REPOSITORY_FILES" "repository"
elif [ "$SCOPE" = "global" ]; then
    install_managed_component "agentic-flow" "$SOURCE_AGENTIC" "$TARGET_AGENTIC" "$SOURCE_AGENTIC_MANAGED_FILES" "$TARGET_AGENTIC/.managed-files"
    install_managed_component "learning-flow/$SELECTED_PROFILE" "$SOURCE_LEARNING" "$TARGET_LEARNING" "$SOURCE_LEARNING_MANAGED_FILES" "$TARGET_LEARNING/.managed-files"
else
    install_component "agentic-flow" "$SOURCE_AGENTIC" "$TARGET_AGENTIC" "$SOURCE_AGENTIC_MANAGED_FILES"
    install_component "learning-flow/$SELECTED_PROFILE" "$SOURCE_LEARNING" "$TARGET_LEARNING" "$SOURCE_LEARNING_MANAGED_FILES"
fi

if [ "$SCOPE" != "linked" ]; then
    for extension_name in $(extension_names "$SELECTED_EXTENSIONS"); do
        extension_root="$ARCHIVE_ROOT/sample/extensions/$extension_name"
        extension_learning="$extension_root/learning-flow"
        extension_manifest="$extension_learning/.extensions/$extension_name/managed-files"
        install_extension_overlay "learning-flow/$extension_name (extension)" "$extension_learning" "$TARGET_LEARNING" "$extension_manifest"
    done

    if [ "$MODE" = "update" ] || [ "$MODE" = "replace" ]; then
        for installed_extension in $(extension_names "$INSTALLED_EXTENSIONS"); do
            case ",$SELECTED_EXTENSIONS," in
                *",$installed_extension,"*) ;;
                *)
                    remove_retired_managed_files "$TARGET_LEARNING" "$TARGET_LEARNING/.extensions/$installed_extension/managed-files" /dev/null
                    log "Removed $installed_extension extension files"
                    ;;
            esac
        done
        if [ -f "$TARGET_LEARNING/.extension-managed-files" ]; then
            legacy_extension="$(read_profile_file "$TARGET_LEARNING/.extension-name")"
            current_legacy_manifest="/dev/null"
            if [ -n "$legacy_extension" ]; then
                case ",$SELECTED_EXTENSIONS," in
                    *",$legacy_extension,"*) current_legacy_manifest="$ARCHIVE_ROOT/sample/extensions/$legacy_extension/learning-flow/.extensions/$legacy_extension/managed-files" ;;
                esac
            fi
            remove_retired_managed_files "$TARGET_LEARNING" "$TARGET_LEARNING/.extension-managed-files" "$current_legacy_manifest"
        fi
        rm -f "$TARGET_LEARNING/.extension-managed-skills" "$TARGET_LEARNING/.extension-name"
    fi
fi

if [ "$SCOPE" != "global" ]; then
    initialize_local_learning_workspace "$TARGET_PATH" "$SOURCE_LOCAL_HISTORY" "$VAULT_REGISTER"
fi

if [ "$SCOPE" = "linked" ] && [ "$INSTALLED_SCOPE" = "repository" ] && [ "$SKIP_SKILLS" != "true" ]; then
    remove_skills_from_manifest "$SOURCE_AGENTIC_MANAGED_SKILLS" "$TARGET_SKILLS"
    remove_skills_from_manifest "$ARCHIVE_ROOT/sample/profiles/minimal/learning-flow/.managed-skills" "$TARGET_SKILLS"
    remove_skills_from_manifest "$ARCHIVE_ROOT/sample/profiles/full/learning-flow/.managed-skills" "$TARGET_SKILLS"
fi

if [ "$SKIP_SKILLS" != "true" ] && [ "$SCOPE" != "linked" ]; then
    mkdir -p "$TARGET_SKILLS"

    if [ "$MODE" = "replace" ]; then
        remove_skills_from_manifest "$SOURCE_AGENTIC_MANAGED_SKILLS" "$TARGET_SKILLS"
        remove_skills_from_manifest "$ARCHIVE_ROOT/sample/profiles/minimal/learning-flow/.managed-skills" "$TARGET_SKILLS"
        remove_skills_from_manifest "$ARCHIVE_ROOT/sample/profiles/full/learning-flow/.managed-skills" "$TARGET_SKILLS"
    elif [ "$MODE" = "update" ]; then
        remove_skills_from_manifest "$SOURCE_AGENTIC_MANAGED_SKILLS" "$TARGET_SKILLS"
        if [ -n "$INSTALLED_PROFILE" ]; then
            remove_skills_from_manifest "$ARCHIVE_ROOT/sample/profiles/$INSTALLED_PROFILE/learning-flow/.managed-skills" "$TARGET_SKILLS"
        fi
        if [ "$INSTALLED_PROFILE" != "$SELECTED_PROFILE" ]; then
            remove_skills_from_manifest "$SOURCE_LEARNING_MANAGED_SKILLS" "$TARGET_SKILLS"
        fi
    fi

    install_skills_from_manifest "$SOURCE_COMMON_SKILLS" "$SOURCE_AGENTIC_MANAGED_SKILLS" "$TARGET_SKILLS"
    install_skills_from_manifest "$SOURCE_PROFILE_SKILLS" "$SOURCE_LEARNING_MANAGED_SKILLS" "$TARGET_SKILLS"
    for extension_name in $(extension_names "$SELECTED_EXTENSIONS"); do
        extension_root="$ARCHIVE_ROOT/sample/extensions/$extension_name"
        install_skills_from_manifest "$extension_root/.agents/skills" "$extension_root/learning-flow/.extensions/$extension_name/managed-skills" "$TARGET_SKILLS"
    done
fi

if [ "$SKIP_ROOT_AGENTS" = "true" ]; then
    ROOT_AGENTS_MODE="skip"
fi
RESOLVED_ROOT_AGENTS_MODE="$(resolve_root_agents_mode "$TARGET_PATH" "$ROOT_AGENTS_MODE")"
case "$RESOLVED_ROOT_AGENTS_MODE" in
    integrate)
        [ -f "$SOURCE_ROOT_POINTER" ] || { echo "Root pointer template is missing." >&2; exit 1; }
        if [ -f "$TARGET_PATH/AGENTS.md" ]; then
            append_root_pointer "$TARGET_PATH/AGENTS.md" "$SOURCE_ROOT_POINTER"
        elif [ -f "$SOURCE_ROOT_AGENTS" ]; then
            cp "$SOURCE_ROOT_AGENTS" "$TARGET_PATH/AGENTS.md"
            log "Created lean Pocok-informed root AGENTS.md"
        fi
        ;;
    initialize)
        if [ -e "$TARGET_PATH/AGENTS.md" ]; then
            [ -f "$TARGET_PATH/AGENTS.md" ] || { echo "Root AGENTS.md exists but is not a file." >&2; exit 1; }
            append_root_pointer "$TARGET_PATH/AGENTS.md" "$SOURCE_ROOT_POINTER"
        elif [ -f "$SOURCE_ROOT_AGENTS" ]; then
            cp "$SOURCE_ROOT_AGENTS" "$TARGET_PATH/AGENTS.md"
            log "Created lean Pocok-informed root AGENTS.md"
        fi
        ;;
    preserve)
        if [ -e "$TARGET_PATH/AGENTS.md" ]; then log "Existing root AGENTS.md preserved"; else log "Root AGENTS.md left absent"; fi
        ;;
    skip) log "Root AGENTS.md integration skipped" ;;
esac

set_root_integration_state "$TARGET_AGENTIC/SETTINGS.md" "$RESOLVED_ROOT_AGENTS_MODE"

if [ -n "$RELEASE_TAG" ]; then
    FRAMEWORK_VERSION="$RELEASE_TAG"
else
    FRAMEWORK_VERSION="${RESOLVED_COMMIT:-unknown}"
fi

write_install_scope_marker "$TARGET_LEARNING/.install-scope" "$SCOPE" "$FRAMEWORK_VERSION" "$GLOBAL_VERSION"

if [ "$VAULT_INIT" = "true" ]; then
    RESOLVED_VAULT="$(resolve_learning_vault_root)"
    mkdir -p "$RESOLVED_VAULT"
    RESOLVED_VAULT="$(cd "$RESOLVED_VAULT" && pwd)"
    initialize_learning_vault "$RESOLVED_VAULT" "$SOURCE_VAULT" "$SOURCE_VAULT_POWERSHELL" "$SOURCE_VAULT_SHELL"
    if [ "$VAULT_REGISTER" = "true" ]; then
        if ! sh "$RESOLVED_VAULT/scripts/register-vault.sh" register --source "$TARGET_PATH" --vault-path "$RESOLVED_VAULT"; then
            initialize_local_learning_workspace "$TARGET_PATH" "$SOURCE_LOCAL_HISTORY" "false"
            exit 1
        fi
    fi
fi

if [ "$SCOPE" = "linked" ] && [ -n "$GLOBAL_VERSION" ] && [ "$GLOBAL_VERSION" != "$FRAMEWORK_VERSION" ]; then
    log "WARNING: this repository was linked at $FRAMEWORK_VERSION but $GLOBAL_ROOT holds $GLOBAL_VERSION. Reinstall one of them so the routing contract and the repository state agree."
fi
if [ "$SCOPE" = "repository" ] && [ "$(read_marker_field "$GLOBAL_MARKER" scope)" = "global" ]; then
    log "WARNING: a global installation exists at $GLOBAL_ROOT. This repository now carries its own copy of every managed skill, so the host agent will discover each one twice. Use --scope linked instead unless the duplication is intended."
fi

printf '\n%s\n' "Codebase Learning Flow"
if [ -n "$RELEASE_TAG" ]; then
    printf 'Version: %s\n' "$RELEASE_TAG"
    if [ -n "$PACKAGE_FILE" ]; then
        printf 'Source: packaged release (local package file, unverified)\n'
    else
        printf 'Source: packaged release (checksum verified)\n'
    fi
else
    printf 'Version: %s (ref: %s)\n' "$RESOLVED_COMMIT" "$REF"
    printf 'Source: development checkout (mutable unless ref is a commit or tag)\n'
fi
printf 'Scope: %s (%s)\n' "$SCOPE" "$TARGET_PATH"

log "Installation complete: scope=$SCOPE profile=$SELECTED_PROFILE extension=${SELECTED_EXTENSIONS:-none} mode=$MODE root-agents=$RESOLVED_ROOT_AGENTS_MODE"
if [ "$SCOPE" = "global" ]; then
    printf '\n%s\n' "Next step:"
    printf '%s\n' "Configure your agent host to discover this global installation; see $TARGET_AGENTIC/HOST_INTEGRATION.md."
    printf '%s\n' "Then run the installer with --scope linked inside a repository when it should have its own learning state."
    exit 0
fi
printf '\n%s\n' "Suggested first instruction:"
printf '%s\n' "Start with my current task. Quietly verify the installed workflow, surface only meaningful instruction conflicts, teach the relevant code and domain path while working, and persist only verified findings that will be useful again."
