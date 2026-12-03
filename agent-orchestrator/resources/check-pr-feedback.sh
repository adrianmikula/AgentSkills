#!/bin/bash
# Check open pull requests for new human feedback: issue comments, PR reviews,
# and inline PR review comments submitted since the last poll. Read-only
# (GitHub API GETs only).
# Usage: ./check-pr-feedback.sh <owner> <repo> [state-file]
#
# Output: JSON object on stdout, e.g.:
#   {
#     "issue_comments": [{"pr_number":123,"pr_title":"...","headRefName":"...","comment_id":456,"author":"alice","created_at":"...","url":"...","body_preview":"..."}],
#     "reviews": [{"pr_number":123,"pr_title":"...","headRefName":"...","review_id":789,"state":"CHANGES_REQUESTED","author":"alice","submitted_at":"...","url":"...","body_preview":"..."}],
#     "review_comments": [{"pr_number":123,"pr_title":"...","headRefName":"...","comment_id":321,"review_id":790,"author":"alice","created_at":"...","url":"...","path":"src/foo.sh","line":42,"diff_hunk_preview":"...","body_preview":"..."}]
#   }
# All arrays are empty when there is no new feedback.
#
# Human-only filter: bot authors are excluded (user.type == "Bot" or login
# ending in "[bot]"), so CI bots and GitHub Actions never create work items.
# PR-review and follow-up subagents authenticate with the same user account as
# humans, so author-based filtering cannot tell them apart. Instead, every
# comment/review an agent posts MUST end with the HTML marker
#   <!-- agent-orchestrator -->
# (see resources/pr-review-prompt-template.md and
# resources/pr-maintenance-prompt-template.md). Any item whose body contains
# that marker is treated as agent-authored and never emitted as human
# feedback. Comments posted before this convention existed are NOT marked;
# as a fallback, bodies that start with the review template's mandated
# "**Severity: blocker|major|minor-serious**" prefix are also treated as
# agent-authored (that prefix is the PR-review subagent's finding format).
#
# Filtering is by created_at/submitted_at (not updated_at), so editing an old
# comment does not re-report it; the ?since= API param is only used to reduce
# payload size (it filters on updated_at server-side).
#
# State file: last-seen markers are stored per PR per feed under the
# top-level "pr_feedback_seen" object:
#   "pr_feedback_seen": {
#     "<pr_number>": {
#       "issue_comments": "<iso8601 timestamp>",
#       "reviews": "<iso8601 timestamp>",
#       "review_comments": "<iso8601 timestamp>"
#     }
#   }
# The poll time is stored under "last_pr_feedback_poll". The state file is
# created if it does not exist; existing keys are preserved. Legacy state
# files that store a plain "<pr_number>": "<iso8601>" string are migrated
# transparently (the string is used as the marker for every feed). A feed's
# marker is only advanced when that feed's API call succeeded during the
# poll, so one failing endpoint can never cause another feed's unseen items
# to be skipped. Markers advance only to timestamps actually observed, so
# feedback submitted mid-poll is still caught on the next run. PRs with no
# new feedback keep their previous markers. Reviews are always re-scanned
# (the reviews endpoint has no "since" param); comment feeds pass `since` to
# shrink the payload but still filter client-side on created_at.
#
# Orchestrator routing (see Skill.md Phase 6 and resources/README.md):
# detected feedback items are work items routed to a follow-up agent on the
# SAME PR branch (never a new PR, never a force-push). Deduplicate with the
# PR-maintenance agent rules: at most one maintenance/follow-up agent at a
# time, and never re-assign feedback for a PR that already has an active
# follow-up agent.

set -e

OWNER=$1
REPO=$2
STATE_FILE=${3:-.orchestrator-state.json}

if [ -z "$OWNER" ] || [ -z "$REPO" ]; then
    echo "Usage: $0 <owner> <repo> [state-file]" >&2
    echo "Example: $0 adrianmikula AgentSkills .orchestrator-state.json" >&2
    exit 1
fi

# Check if gh CLI is installed
if ! command -v gh &> /dev/null; then
    echo "Error: GitHub CLI (gh) is not installed. Please install it first." >&2
    exit 1
fi

# Check if authenticated
gh auth status &> /dev/null || {
    echo "Error: Not authenticated with GitHub CLI. Run 'gh auth login' first." >&2
    exit 1
}

# Check if jq is installed
if ! command -v jq &> /dev/null; then
    echo "Error: jq is not installed. Please install it first." >&2
    exit 1
fi

# Marker that agent-posted PR comments/reviews must carry so this detector can
# exclude them (agents share the human's gh-authenticated account).
AGENT_MARKER='<!-- agent-orchestrator -->'

NOW=$(date -u +%Y-%m-%dT%H:%M:%SZ)

# Load last-seen markers per PR per feed (empty object on first run / missing
# file). Values may be legacy plain strings; they are normalized per feed at
# read time.
if [ -f "$STATE_FILE" ]; then
    SEEN=$(jq '.pr_feedback_seen // {}' "$STATE_FILE")
else
    SEEN='{}'
fi

# Fetch open PRs
PRS=$(gh pr list --repo "$OWNER/$REPO" --state open --limit 100 \
    --json number,title,headRefName,createdAt)

COMMENTS_FILE=$(mktemp)
REVIEWS_FILE=$(mktemp)
REVIEW_COMMENTS_FILE=$(mktemp)
PR_FEEDS_FILE=$(mktemp)
trap 'rm -f "$COMMENTS_FILE" "$REVIEWS_FILE" "$REVIEW_COMMENTS_FILE" "$PR_FEEDS_FILE"' EXIT

echo "[]" > "$COMMENTS_FILE"
echo "[]" > "$REVIEWS_FILE"
echo "[]" > "$REVIEW_COMMENTS_FILE"
: > "$PR_FEEDS_FILE"

# Fetch all pages of a GitHub API endpoint and merge them into a single JSON
# array (gh api --paginate emits one JSON document per page; `jq -s 'add'`
# concatenates the page arrays). Stores the merged array in $3 and sets
# FEED_OK=1 plus FEED_MAX (newest timestamp field value seen, or empty).
# On any API/parse failure sets FEED_OK=0, leaves $3 untouched, and still
# returns 0 so `set -e` never aborts the poll.
fetch_feed() {
    # $1 = API path, $2 = timestamp field for marker advancement, $3 = raw output file
    FEED_OK=0
    FEED_MAX=""
    local raw merged
    if raw=$(gh api --paginate "$1" 2>/dev/null); then
        if merged=$(printf '%s' "$raw" | jq -s 'add // []' 2>/dev/null); then
            printf '%s' "$merged" > "$3"
            FEED_OK=1
            FEED_MAX=$(printf '%s' "$merged" | jq -r --arg f "$2" \
                '[.[] | .[$f] // empty | select(type == "string" and . != "")] | max // empty' \
                2>/dev/null || true)
        fi
    fi
    return 0
}

# Last-seen marker for one PR+feed; handles both the current object form and
# the legacy plain-string form. Prints an empty string when there is none.
feed_marker() {
    # $1 = pr number, $2 = feed name
    printf '%s' "$SEEN" | jq -r --argjson n "$1" --arg f "$2" \
        '.[$n | tostring] as $m
         | if ($m | type) == "object" then ($m[$f] // "")
           elif ($m | type) == "string" then $m
           else "" end' 2>/dev/null || true
}

# Emit accumulated items for one feed into its output file.
accumulate() {
    # $1 = items JSON array, $2 = output file
    local len tmp
    len=$(printf '%s' "$1" | jq 'length' 2>/dev/null || echo 0)
    if [ "$len" -gt 0 ] 2>/dev/null; then
        tmp=$(mktemp)
        if jq --argjson e "$1" '. + $e' "$2" > "$tmp" 2>/dev/null; then
            mv "$tmp" "$2"
        else
            rm -f "$tmp"
        fi
    fi
    return 0
}

# Iterate PR numbers without a subshell so we can accumulate results.
for pr_number in $(echo "$PRS" | jq -r '.[].number'); do
    PR_INFO=$(echo "$PRS" | jq --argjson n "$pr_number" '.[] | select(.number == $n)')
    PR_TITLE=$(echo "$PR_INFO" | jq -r '.title')
    HEAD_REF=$(echo "$PR_INFO" | jq -r '.headRefName')
    PR_CREATED=$(echo "$PR_INFO" | jq -r '.createdAt')

    # Per-feed results captured into IC_*/RV_*/RC_* right after each fetch,
    # because fetch_feed reuses the FEED_OK/FEED_MAX globals.
    IC_OK=0; IC_MAX=""
    RV_OK=0; RV_MAX=""
    RC_OK=0; RC_MAX=""

    # ------------------------------------------------------------------
    # Feed 1: issue comments (?since= filters on updated_at server-side;
    # we filter on created_at client-side)
    # ------------------------------------------------------------------
    IC_SINCE=$(feed_marker "$pr_number" issue_comments)
    IC_SINCE=${IC_SINCE:-$PR_CREATED}
    IC_RAW=$(mktemp)
    fetch_feed "repos/$OWNER/$REPO/issues/$pr_number/comments?since=$IC_SINCE&per_page=100" \
        created_at "$IC_RAW"
    IC_OK=$FEED_OK
    IC_MAX=$FEED_MAX

    NEW_COMMENTS='[]'
    if [ "$IC_OK" -eq 1 ]; then
        NEW_COMMENTS=$(jq --arg since "$IC_SINCE" --arg m "$AGENT_MARKER" \
            --argjson n "$pr_number" --arg t "$PR_TITLE" --arg h "$HEAD_REF" \
            '[.[] | select((.user.type // "") != "Bot"
                          and (((.user.login // "") | endswith("[bot]")) | not)
                          and (((.body // "") | contains($m)) | not)
                          and (((.body // "") | test("^\\*\\*Severity: (blocker|major|minor-serious)\\*\\*")) | not)
                          and ((.created_at // "") > $since))
             | {pr_number: $n, pr_title: $t, headRefName: $h,
                      comment_id: .id, author: .user.login, created_at,
                      url: .html_url, body_preview: ((.body // "") | .[0:200])}]' \
            "$IC_RAW" 2>/dev/null || echo "[]")
    fi
    rm -f "$IC_RAW"
    accumulate "$NEW_COMMENTS" "$COMMENTS_FILE"

    # ------------------------------------------------------------------
    # Feed 2: PR reviews (no since param; filter client-side)
    # ------------------------------------------------------------------
    RV_SINCE=$(feed_marker "$pr_number" reviews)
    RV_SINCE=${RV_SINCE:-$PR_CREATED}
    RV_RAW=$(mktemp)
    fetch_feed "repos/$OWNER/$REPO/pulls/$pr_number/reviews?per_page=100" \
        submitted_at "$RV_RAW"
    RV_OK=$FEED_OK
    RV_MAX=$FEED_MAX

    NEW_REVIEWS='[]'
    if [ "$RV_OK" -eq 1 ]; then
        NEW_REVIEWS=$(jq --arg since "$RV_SINCE" --arg m "$AGENT_MARKER" \
            --argjson n "$pr_number" --arg t "$PR_TITLE" --arg h "$HEAD_REF" \
            '[.[] | select(.state != "PENDING"
                          and ((.user.type // "") != "Bot")
                          and (((.user.login // "") | endswith("[bot]")) | not)
                          and (((.body // "") | contains($m)) | not)
                          and ((.submitted_at // "") > $since)
                          and (((.body // "") != "") or .state == "CHANGES_REQUESTED"))
             | {pr_number: $n, pr_title: $t, headRefName: $h,
                      review_id: .id, state, author: .user.login, submitted_at,
                      url: .html_url, body_preview: ((.body // "") | .[0:200])}]' \
            "$RV_RAW" 2>/dev/null || echo "[]")
    fi
    rm -f "$RV_RAW"
    accumulate "$NEW_REVIEWS" "$REVIEWS_FILE"

    # ------------------------------------------------------------------
    # Feed 3: inline PR review comments (diff-anchored; ?since= filters on
    # updated_at server-side, we filter on created_at client-side)
    # ------------------------------------------------------------------
    RC_SINCE=$(feed_marker "$pr_number" review_comments)
    RC_SINCE=${RC_SINCE:-$PR_CREATED}
    RC_RAW=$(mktemp)
    fetch_feed "repos/$OWNER/$REPO/pulls/$pr_number/comments?since=$RC_SINCE&per_page=100" \
        created_at "$RC_RAW"
    RC_OK=$FEED_OK
    RC_MAX=$FEED_MAX

    NEW_REVIEW_COMMENTS='[]'
    if [ "$RC_OK" -eq 1 ]; then
        NEW_REVIEW_COMMENTS=$(jq --arg since "$RC_SINCE" --arg m "$AGENT_MARKER" \
            --argjson n "$pr_number" --arg t "$PR_TITLE" --arg h "$HEAD_REF" \
            '[.[] | select((.user.type // "") != "Bot"
                          and (((.user.login // "") | endswith("[bot]")) | not)
                          and (((.body // "") | contains($m)) | not)
                          and (((.body // "") | test("^\\*\\*Severity: (blocker|major|minor-serious)\\*\\*")) | not)
                          and ((.created_at // "") > $since))
             | {pr_number: $n, pr_title: $t, headRefName: $h,
                      comment_id: .id, review_id: .pull_request_review_id,
                      author: .user.login, created_at,
                      url: .html_url, path: (.path // ""),
                      line: (.line // .original_line // null),
                      diff_hunk_preview: ((.diff_hunk // "") | .[0:300]),
                      body_preview: ((.body // "") | .[0:200])}]' \
            "$RC_RAW" 2>/dev/null || echo "[]")
    fi
    rm -f "$RC_RAW"
    accumulate "$NEW_REVIEW_COMMENTS" "$REVIEW_COMMENTS_FILE"

    # Record this PR's per-feed fetch outcome + newest observed timestamp.
    # A feed that failed (ok=false) keeps its previous marker untouched when
    # the seen map is rebuilt below.
    jq -nc \
        --argjson number "$pr_number" --arg createdAt "$PR_CREATED" \
        --argjson ic_ok "$IC_OK" --arg ic_max "$IC_MAX" \
        --argjson rv_ok "$RV_OK" --arg rv_max "$RV_MAX" \
        --argjson rc_ok "$RC_OK" --arg rc_max "$RC_MAX" \
        '{number: $number, createdAt: $createdAt,
          feeds: {
            issue_comments:  {ok: ($ic_ok == 1), max: (if $ic_max == "" then null else $ic_max end)},
            reviews:         {ok: ($rv_ok == 1), max: (if $rv_max == "" then null else $rv_max end)},
            review_comments: {ok: ($rc_ok == 1), max: (if $rc_max == "" then null else $rc_max end)}
          }}' >> "$PR_FEEDS_FILE"
done

# De-duplicate defensively (an item should only ever appear once)
COMMENTS=$(jq 'unique_by(.comment_id)' "$COMMENTS_FILE")
REVIEWS=$(jq 'unique_by(.review_id)' "$REVIEWS_FILE")
REVIEW_COMMENTS=$(jq 'unique_by(.comment_id)' "$REVIEW_COMMENTS_FILE")

PR_FEEDS=$(jq -s '.' "$PR_FEEDS_FILE")

# Build the new per-feed seen map. For each open PR and each feed whose API
# call succeeded, the marker becomes the max of (previous marker, newest
# observed timestamp for that feed, PR creation time). Feeds that failed keep
# their previous marker verbatim; legacy string markers are expanded to all
# three feeds before merging. Closed/merged PRs keep whatever markers they
# had (harmless; they are not polled).
NEW_SEEN=$(jq -n --argjson seen "$SEEN" --argjson feeds "$PR_FEEDS" '
    # Normalize a marker value: legacy "<ts>" string -> all three feeds.
    def norm:
        if type == "string" then {issue_comments: ., reviews: ., review_comments: .}
        elif type == "object" then .
        else {} end;
    ($seen | with_entries(.value |= norm)) as $base
    | reduce $feeds[] as $pr ($base;
        reduce (($pr.feeds | to_entries) | map(select(.value.ok == true)) | .[]) as $f (.;
            .[$pr.number | tostring] = (
                ((.[$pr.number | tostring] // {}) | norm) as $cur
                | $cur + {($f.key): (
                    [$cur[$f.key] // "", ($f.value.max // ""), $pr.createdAt]
                    | map(select(type == "string" and . != ""))
                    | max // ""
                  )}
            )
        )
    )
    # Drop empty-string feed markers, then drop PRs left with no markers.
    | with_entries(.value |= with_entries(select(.value != "")))
    | with_entries(select(.value != {}))')

# Persist markers + poll timestamp back to the state file (create if missing,
# preserve all existing keys, write atomically).
if [ -f "$STATE_FILE" ]; then
    TMP=$(mktemp)
    jq --argjson seen "$NEW_SEEN" --arg now "$NOW" \
        '.pr_feedback_seen = $seen | .last_pr_feedback_poll = $now' \
        "$STATE_FILE" > "$TMP" && mv "$TMP" "$STATE_FILE"
else
    jq -n --argjson seen "$NEW_SEEN" --arg now "$NOW" \
        '{pr_feedback_seen: $seen, last_pr_feedback_poll: $now}' > "$STATE_FILE"
fi

# Emit result JSON
jq -n --argjson comments "$COMMENTS" --argjson reviews "$REVIEWS" \
    --argjson review_comments "$REVIEW_COMMENTS" \
    '{issue_comments: $comments, reviews: $reviews, review_comments: $review_comments}'
