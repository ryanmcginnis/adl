#!/bin/bash
# archive.org stream downloader
# Downloads segmented video streams from archive.org and merges them into a single video file.

set -euo pipefail

# Display help information
if [ "${1:-}" == "-h" ] || [ "${1:-}" == "--help" ]; then
    cat << EOF
Usage:
    $0 [URL] [OUTPUT_DIRECTORY]
Description:
    Downloads video streams from archive.org and merges them into a single video file.
EOF
    exit 0
fi

# Require a URL argument
if [ "$#" -eq 0 ] || [ -z "${1:-}" ]; then
    echo "Error: A URL is required." >&2
    exit 1
fi

# Validate necessary commands are installed
check_dependency() {
    if ! command -v "$1" &> /dev/null; then
        echo "Error: Required command '$1' is not installed or not in PATH." >&2
        return 1
    fi
}

check_dependency wget || exit 1
check_dependency xidel || exit 1
check_dependency ffmpeg || exit 1

# Set output directory: explicit argument wins, then the default
DEFAULT_OUTPUT='/mnt/news/'
OUTPUT=''

if [ -n "${2:-}" ] && [ -d "$2" ]; then
    OUTPUT="$2"
elif [ -d "$DEFAULT_OUTPUT" ]; then
    OUTPUT="$DEFAULT_OUTPUT"
else
    echo 'Error: No output directory found.' >&2
    exit 1
fi

echo "Output directory: $OUTPUT"

# Create a temporary folder and always clean it up
TEMPORARY=$(mktemp -d)
trap 'rm -rf "$TEMPORARY"' EXIT
echo "Saving temporary files to $TEMPORARY"

# Get the list of segments for the URL provided
LINKS=$(xidel -s "$1" -e "json(//input[@class='js-tv3-init']/@value)/(TV3.clipstream_clips)()")

# Verify URL and prepare filename
URL=$(echo "$1" | awk -F 'details/' '{print $2}' | awk -F '/' '{print $1}')

if [ -z "$URL" ]; then
    echo "Error: URL was malformed after it was processed." >&2
    exit 1
fi

if [ -z "$LINKS" ]; then
    echo "Error: Couldn't parse links." >&2
    exit 1
fi

# Download the segments and build the concat list in order as we go.
# Writing the list during download avoids fragile filename sorting entirely.
CONCAT_LIST="$TEMPORARY/concat.txt"
: > "$CONCAT_LIST"
COUNTER=0
for i in $LINKS; do
    echo "Downloading $i"
    out="$TEMPORARY/${URL}_${COUNTER}.mp4"
    wget "$i" -O "$out" || {
        echo "Download failed for $i" >&2
        exit 1
    }
    printf "file '%s'\n" "$out" >> "$CONCAT_LIST"
    COUNTER=$((COUNTER + 1))
done

echo "Merging segments..."
# Re-encode through the concat demuxer. A stream copy (-c copy) leaves each
# segment's original timestamps intact, which is what causes the visible
# artifacts between clips. Re-encoding normalizes timing and stream params.
ffmpeg -y \
    -f concat -safe 0 \
    -fflags +genpts \
    -i "$CONCAT_LIST" \
    -c:v libx264 -crf 18 -preset veryfast -pix_fmt yuv420p \
    -vsync cfr \
    -c:a aac -b:a 192k \
    -movflags +faststart \
    "$OUTPUT/$URL.mp4" || {
    echo "Error during merge." >&2
    exit 1
}

echo "Done: $OUTPUT/$URL.mp4"
