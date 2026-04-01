#!/usr/bin/env bash

# Disk Analyzer – pure-bash HTTP server
# Replaces app.py while keeping the same browser UI

PORT="${PORT:-5000}"
START_PATH="${START_PATH:-$HOME}"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# ─── Handler mode (one instance per connection, called by socat) ─────────────
if [[ "${1:-}" == "--handler" ]]; then

urldecode() {
    local s="${1//+/ }"
    printf '%b' "${s//%/\\x}"
}

# Escape a value for embedding in a JSON string
json_escape() {
    local s="$1"
    s="${s//\\/\\\\}"
    s="${s//\"/\\\"}"
    s="${s//$'\n'/\\n}"
    s="${s//$'\r'/\\r}"
    s="${s//$'\t'/\\t}"
    printf '%s' "$s"
}

format_size() {
    awk -v b="$1" 'BEGIN{
        if      (b < 1024)          printf "%.2f B",   b
        else if (b < 1048576)       printf "%.2f KB",  b/1024
        else if (b < 1073741824)    printf "%.2f MB",  b/1048576
        else if (b < 1099511627776) printf "%.2f GB",  b/1073741824
        else                        printf "%.2f TB",  b/1099511627776
    }'
}

get_ext() {
    local path="$1"
    if [ -d "$path" ]; then echo "folder"; return; fi
    local name="${path##*/}"
    local ext="${name##*.}"
    if [ "$ext" = "$name" ] || [ -z "$ext" ]; then
        echo "no extension"
    else
        printf '.%s' "$ext" | tr '[:upper:]' '[:lower:]'
    fi
}

format_date() {
    local epoch="$1"
    [[ "$epoch" =~ ^[0-9]+$ ]] || { echo "N/A"; return; }
    (( epoch == 0 )) && { echo "N/A"; return; }
    date -d "@$epoch" '+%Y-%m-%d %H:%M:%S' 2>/dev/null || echo "N/A"
}

get_item_size() {
    local path="$1"
    if [ -f "$path" ]; then
        stat -c '%s' "$path" 2>/dev/null || echo 0
    else
        du -sb "$path" 2>/dev/null | awk '{print $1}' || echo 0
    fi
}

gen_breadcrumbs() {
    local path="$1"
    local -a parts=()
    local current="$path"
    while true; do
        parts=("$current" "${parts[@]:+"${parts[@]}"}")
        local parent
        parent="$(dirname "$current")"
        [ "$parent" = "$current" ] && break
        current="$parent"
    done

    local first=true
    printf '['
    for p in "${parts[@]}"; do
        $first || printf ','
        local name="${p##*/}"
        [ -z "$name" ] && name="/"
        printf '{"name":"%s","path":"%s"}' "$(json_escape "$name")" "$(json_escape "$p")"
        first=false
    done
    printf ']'
}

# Parse a single query-string param: get_param "key" "a=1&key=val&b=2"
get_param() {
    local key="$1" qs="$2"
    local raw
    raw="$(printf '%s' "$qs" | grep -oE "(^|&)${key}=[^&]*" | head -1 | sed 's/^[^=]*=//')"
    urldecode "$raw"
}

handle_scan() {
    local qs="$1"
    local path
    path="$(get_param path "$qs")"
    [ -z "$path" ] && path="$START_PATH"

    path="$(realpath "$path" 2>/dev/null)" \
        || { printf '{"status":"error","message":"Invalid path"}'; return; }

    if [ ! -e "$path" ]; then
        printf '{"status":"error","message":"Path does not exist"}'; return
    fi
    if [ ! -d "$path" ]; then
        printf '{"status":"error","message":"Not a directory"}'; return
    fi

    local -a items=()
    local -a item_sizes=()

    while IFS= read -r -d $'\0' entry; do
        local name="${entry##*/}"
        # skip hidden
        [[ "$name" == .* ]] && continue

        local is_dir=false
        [ -d "$entry" ] && is_dir=true

        local size
        size="$(get_item_size "$entry")"

        local ext
        ext="$(get_ext "$entry")"

        local mtime=0 ctime=0 atime=0
        local stat_out
        if stat_out="$(stat -c '%Y %Z %X' "$entry" 2>/dev/null)"; then
            mtime="$(awk '{print $1}' <<< "$stat_out")"
            ctime="$(awk '{print $2}' <<< "$stat_out")"
            atime="$(awk '{print $3}' <<< "$stat_out")"
        fi

        local type="file"
        $is_dir && type="folder"
        local is_dir_json="false"
        $is_dir && is_dir_json="true"

        local item
        item="$(printf '{"name":"%s","size":%s,"size_human":"%s","type":"%s","path":"%s","extension":"%s","modified":"%s","created":"%s","accessed":"%s","is_dir":%s}' \
            "$(json_escape "$name")" \
            "$size" \
            "$(json_escape "$(format_size "$size")")" \
            "$type" \
            "$(json_escape "$entry")" \
            "$(json_escape "$ext")" \
            "$(format_date "$mtime")" \
            "$(format_date "$ctime")" \
            "$(format_date "$atime")" \
            "$is_dir_json")"

        items+=("$item")
        item_sizes+=("$size")
    done < <(find "$path" -maxdepth 1 -mindepth 1 -print0 2>/dev/null)

    # Sort items by size descending via temp file
    local -a sorted_items=()
    if [ "${#items[@]}" -gt 0 ]; then
        local tmp_sort
        tmp_sort="$(mktemp)"
        for i in "${!items[@]}"; do
            printf '%020d\t%s\n' "${item_sizes[$i]}" "${items[$i]}" >> "$tmp_sort"
        done
        while IFS=$'\t' read -r _ item; do
            sorted_items+=("$item")
        done < <(sort -rn "$tmp_sort")
        rm -f "$tmp_sort"
    fi

    # Build JSON array
    local items_json
    if [ "${#sorted_items[@]}" -eq 0 ]; then
        items_json="[]"
    else
        items_json="$(
            first=true
            printf '['
            for item in "${sorted_items[@]}"; do
                $first || printf ','
                printf '%s' "$item"
                first=false
            done
            printf ']'
        )"
    fi

    # Total size
    local total_size=0
    if [ "${#item_sizes[@]}" -gt 0 ]; then
        for s in "${item_sizes[@]}"; do
            total_size=$(( total_size + s ))
        done
    fi

    local breadcrumbs
    breadcrumbs="$(gen_breadcrumbs "$path")"

    local parent_path
    parent_path="$(dirname "$path")"
    [ "$parent_path" = "$path" ] && parent_path=""

    printf '{"status":"success","current_path":"%s","parent_path":"%s","breadcrumbs":%s,"data":%s,"total_items":%d,"total_size":%d,"total_size_human":"%s"}' \
        "$(json_escape "$path")" \
        "$(json_escape "$parent_path")" \
        "$breadcrumbs" \
        "$items_json" \
        "${#sorted_items[@]}" \
        "$total_size" \
        "$(json_escape "$(format_size "$total_size")")"
}

handle_file_info() {
    local qs="$1"
    local path
    path="$(get_param path "$qs")"

    if [ ! -e "$path" ]; then
        printf '{"status":"error","message":"File not found"}'; return
    fi

    local is_dir=false
    [ -d "$path" ] && is_dir=true

    local size ext mtime=0 ctime=0 atime=0 perms="N/A" inode=0
    size="$(get_item_size "$path")"
    ext="$(get_ext "$path")"

    local stat_out
    if stat_out="$(stat -c '%Y %Z %X %a %i' "$path" 2>/dev/null)"; then
        mtime="$(awk '{print $1}' <<< "$stat_out")"
        ctime="$(awk '{print $2}' <<< "$stat_out")"
        atime="$(awk '{print $3}' <<< "$stat_out")"
        perms="$(awk '{print $4}' <<< "$stat_out")"
        inode="$(awk '{print $5}' <<< "$stat_out")"
    fi

    local type="file"; $is_dir && type="folder"
    local is_dir_json="false"; $is_dir && is_dir_json="true"

    printf '{"status":"success","info":{"name":"%s","path":"%s","type":"%s","size":%s,"size_human":"%s","extension":"%s","modified":"%s","created":"%s","accessed":"%s","permissions":"%s","inode":%s,"is_dir":%s}}' \
        "$(json_escape "${path##*/}")" \
        "$(json_escape "$path")" \
        "$type" \
        "$size" \
        "$(json_escape "$(format_size "$size")")" \
        "$(json_escape "$ext")" \
        "$(format_date "$mtime")" \
        "$(format_date "$ctime")" \
        "$(format_date "$atime")" \
        "$perms" \
        "$inode" \
        "$is_dir_json"
}

serve_html() {
    awk -v p="$START_PATH" '{
        gsub(/__START_PATH__/, p)
        print
    }' "${SCRIPT_DIR}/templates/index.html"
}

# ── Parse incoming HTTP request ───────────────────────────────────────────────

IFS= read -r request_line
request_line="${request_line%%$'\r'}"

req_method=""
req_path_raw=""
read -r req_method req_path_raw _ <<< "$request_line"

# Consume headers
while IFS= read -r header; do
    header="${header%%$'\r'}"
    [ -z "$header" ] && break
done

# Split path from query string
req_path="${req_path_raw%%\?*}"
req_qs=""
[[ "$req_path_raw" == *"?"* ]] && req_qs="${req_path_raw#*\?}"

# Route
response_body=""
content_type="application/json"
status="200 OK"

case "$req_path" in
    /)
        content_type="text/html; charset=utf-8"
        response_body="$(serve_html)"
        ;;
    /api/scan)
        response_body="$(handle_scan "$req_qs")"
        ;;
    /api/file-info)
        response_body="$(handle_file_info "$req_qs")"
        ;;
    *)
        status="404 Not Found"
        response_body='{"status":"error","message":"Not found"}'
        ;;
esac

# Send response (no Content-Length; Connection: close signals EOF)
printf 'HTTP/1.1 %s\r\n' "$status"
printf 'Content-Type: %s\r\n' "$content_type"
printf 'Connection: close\r\n'
printf '\r\n'
printf '%s' "$response_body"

exit 0
fi

# ─── Server mode ─────────────────────────────────────────────────────────────

if ! command -v socat &>/dev/null; then
    echo "Error: socat is required.  Install: sudo pacman -S socat  (or apt/dnf equivalent)" >&2
    exit 1
fi

echo "Disk Analyzer (bash)"
echo "Directory : $START_PATH"
echo "URL       : http://127.0.0.1:$PORT"
echo "Stop      : Ctrl-C"

exec socat "TCP-LISTEN:${PORT},reuseaddr,fork" \
           "SYSTEM:${SCRIPT_DIR}/server.sh --handler"
