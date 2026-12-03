#!/bin/bash
# ssXXXX の step1〜6（1ファイルまたはフォルダ）と README（図を含む）を、起動してから決めた分数後にコミットし、最後に push する
#
# 使い方（SkillSemi2026 フォルダ上で実行）:
#   確認だけ:  bash ssXXXX/_ignore/scheduled_commit.sh --dry-run
#   本番:      nohup caffeinate -i bash ssXXXX/_ignore/scheduled_commit.sh > /dev/null 2>&1 &
#   止める:    pkill -f scheduled_commit.sh
# ログ: ssXXXX/_ignore/scheduled_commit.log

set -u
cd "$(dirname "$0")/../.." || exit 1   # SkillSemi2026

DIR=ssXXXX
IGN=$DIR/_ignore
LOG=$IGN/scheduled_commit.log
DRY_RUN=0
[ "${1:-}" = "--dry-run" ] && DRY_RUN=1

# 起動してから何分後か|コピー元|コピー先|コミットメッセージ
# 1ファイルの課題: "分|$IGN/step1.cpp|$DIR/ssXXXX.cpp|msg"
# ファイルを分けた課題: "分|$IGN/step1|$DIR|msg"（step1/ の *.cpp *.h を $DIR にコピー）
SCHEDULE=(
    "0|$IGN/step1.cpp|$DIR/ssXXXX.cpp|ssXXXX step1: read processing parameters"
    "42|$IGN/step2.cpp|$DIR/ssXXXX.cpp|ssXXXX step2: load mhd and raw image"
    "79|$IGN/step3.cpp|$DIR/ssXXXX.cpp|ssXXXX step3: add window processing and output"
    "123|$IGN/step4.cpp|$DIR/ssXXXX.cpp|ssXXXX step4: add sobel filter"
    "158|$IGN/step5.cpp|$DIR/ssXXXX.cpp|ssXXXX step5: add moving average and median filter"
    "201|$IGN/final.cpp|$DIR/ssXXXX.cpp|ssXXXX step6: add gaussian filter"
    "214|$IGN/README.md|$DIR/README.md|create README"
)

log() {
    echo "[$(date '+%F %T')] $*" | tee -a "$LOG"
}

START=$(date +%s)
log "start"

# 起動時に GitHub 側の未取り込みのコミットを確認する（あると最後の push で止まるため）
if ! git fetch -q origin; then
    log "ABORT: git fetch に失敗したため中止"
    exit 1
fi
behind=$(git rev-list --count HEAD..origin/main)
if [ "$behind" -gt 0 ]; then
    log "ABORT: origin/main に未取り込みのコミットが ${behind} 個あるため中止。git pull してから起動し直す: $(git log --oneline HEAD..origin/main | tr '\n' ' ')"
    exit 1
fi

for entry in "${SCHEDULE[@]}"; do
    IFS='|' read -r minutes src dst msg <<< "$entry"
    target=$((START + minutes * 60))

    if [ "$DRY_RUN" = 1 ]; then
        log "dry-run: +${minutes}分 ($(date -r "$target" '+%H:%M'))  $src -> $dst  \"$msg\""
        continue
    fi

    # コミットする時刻まで待つ（スリープ復帰後にずれないよう30秒ごとに確認）
    while [ "$(date +%s)" -lt "$target" ]; do
        sleep 30
    done

    # コピーするファイルの一覧（コピー元がフォルダならその中の *.cpp *.h *.hpp）
    if [ -d "$src" ]; then
        files=$(cd "$src" && ls *.cpp *.h *.hpp 2> /dev/null)
        if [ -z "$files" ]; then
            log "ABORT: $src にコードがないため中止 ($msg)"
            exit 1
        fi
        pairs=$(for f in $files; do echo "$src/$f|$dst/$f"; done)
    else
        pairs="$src|$dst"
    fi

    # 手作業の変更を上書きしないよう、コミット済みのファイルに未コミットの変更があれば中止
    for pair in $pairs; do
        d=${pair#*|}
        if git ls-files --error-unmatch "$d" > /dev/null 2>&1 && ! git diff --quiet HEAD -- "$d"; then
            log "ABORT: $d に未コミットの変更があるため中止 ($msg)"
            exit 1
        fi
    done

    added=()
    for pair in $pairs; do
        /bin/cp -f "${pair%%|*}" "${pair#*|}"
        added+=("${pair#*|}")
    done
    # .cpp を含むときは $DIR の全 .cpp をまとめてコンパイルして確認する
    if printf '%s\n' "${added[@]}" | grep -q '\.cpp$' && ! clang++ -std=c++17 -Wall -Wextra -pedantic -o /dev/null "$DIR"/*.cpp 2>> "$LOG"; then
        log "ABORT: コンパイル失敗のため中止 ($msg)"
        exit 1
    fi

    git add "${added[@]}"
    # README の図は *.png が gitignore されているので -f で追加する
    if [ "$dst" = "$DIR/README.md" ]; then
        if ! ls "$DIR"/images/*.png > /dev/null 2>&1; then
            log "ABORT: $DIR/images に図がないため中止 ($msg)"
            exit 1
        fi
        git add -f "$DIR"/images/*.png
    fi
    if git commit -q -m "$msg"; then
        log "committed: $(git log -1 --format='%h %ad %s')"
    else
        log "ABORT: コミット失敗 ($msg)"
        exit 1
    fi
done

# push 前の確認：未 push のコミットに $DIR 直下の .cpp/.h/.hpp、README.md、images/*.png 以外が含まれていたら中止
[ "$DRY_RUN" = 1 ] && { log "dry-run: push origin main"; exit 0; }
git fetch -q origin
others=$(git diff --name-only origin/main...HEAD | grep -v -x -E -e "$DIR/[^/]*\.(cpp|h|hpp)" -e "$DIR/README.md" -e "$DIR/images/[^/]*\.png")
if [ -n "$others" ]; then
    log "ABORT: push 対象に想定外のファイルがあるため push 中止: $others"
    exit 1
fi
# 実行中に GitHub 側へコミットが増えていたら push しない
if [ "$(git rev-list --count HEAD..origin/main)" -gt 0 ]; then
    log "ABORT: 実行中に origin/main にコミットが増えたため push 中止。git pull --no-rebase してから git push する"
    exit 1
fi
log "push: $(git log --oneline origin/main..HEAD | tr '\n' ' ')"
if git push -q origin main 2>> "$LOG"; then
    log "pushed"
else
    log "ABORT: push 失敗"
    exit 1
fi
log "done"
