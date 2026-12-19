#!/bin/bash
# Spotcast's harnesses, plus the hosted upstream suites on a full run.

set -uo pipefail

# Absolute: the workers re-enter this script after the cd, where a relative $0 would not resolve.
SELF="$(cd "$(dirname "$0")" && pwd)/$(basename "$0")"
cd "$(dirname "$0")/.." || exit 1

BIN="${TMPDIR:-/tmp}/tinycast-harness"
mkdir -p "$BIN"

# `--exec` is the worker half: xargs re-enters here once per queued harness.
if [ "${1:-}" = "--exec" ]; then
    shift
    name=$1 opt=$2
    shift 2
    : > "$BIN/$name.running"
    trap 'rm -f "$BIN/$name.running" "$BIN/$name.time"' EXIT
    fail() {
        printf '\033[31mFAIL\033[0m  %-25s %s\n' "$name" "$1"
        : > "$BIN/$name.failed"
        exit 0
    }
    TIMEFORMAT=%1R
    if ! compiled=$( { time swiftc -swift-version 6 "$opt" "$@" "Tests/$name.swift" -o "$BIN/$name" > "$BIN/$name.log" 2>&1; } 2>&1 ); then
        fail "did not compile"
    fi
    { time "$BIN/$name" > "$BIN/$name.log" 2>&1; } 2> "$BIN/$name.time" &
    pid=$!
    # macOS ships no `timeout`, so the worker polls; a wedged harness must fail, not stall.
    ticks=0
    while kill -0 "$pid" 2>/dev/null; do
        if [ "$ticks" -ge $((TINYCAST_TEST_TIMEOUT * 5)) ]; then
            { pkill -KILL -P "$pid"; kill -KILL "$pid"; wait "$pid"; } 2>/dev/null
            printf '\n[run-tests] killed after %ss without finishing\n' "$TINYCAST_TEST_TIMEOUT" >> "$BIN/$name.log"
            fail "timed out after ${TINYCAST_TEST_TIMEOUT}s"
        fi
        ticks=$((ticks + 1))
        sleep 0.2
    done
    wait "$pid"
    status=$?
    took=$(< "$BIN/$name.time")
    if [ "$status" -gt 128 ]; then fail "crashed (signal $((status - 128))) after ${took}s"; fi
    if [ "$status" -ne 0 ]; then fail "assertion failed after ${took}s"; fi
    printf '\033[32mok\033[0m    %-25s %5ss  \033[2m(compile %ss)\033[0m\n' "$name" "$took" "$compiled"
    exit 0
fi

failed=()
ran=0
only="${1:-}"

# `--index` feeds standalone harness compile commands to .compile.
emit_db=0
DB="${TMPDIR:-/tmp}/tinycast-compile-db.json"
if [ "$only" = "--index" ]; then
    emit_db=1
    only=""
    printf '[' > "$DB"
fi

QUEUE="$BIN/queue"
# `--index` queues nothing, so it must never reset the state of a suite already running.
if [ "$emit_db" -eq 0 ]; then
    # Queue, logs and verdicts are shared by path, so a second suite in this $TMPDIR waits its turn.
    if [ -z "${TINYCAST_SUITE_LOCKED:-}" ]; then
        export TINYCAST_SUITE_LOCKED=1
        lockf -k -t 0 "$BIN/suite.lock" true 2>/dev/null || echo "Waiting for the suite already running…" >&2
        exec lockf -k "$BIN/suite.lock" "$SELF" "$@"
    fi
    : > "$QUEUE"
    rm -f "$BIN"/*.failed "$BIN"/*.running
fi

# `slow` dispatches in the first wave; `index` only claims editor flags for a hand-run harness.
run() {
    local opt=-Onone pri=1 index_only=0
    while :; do
        case "$1" in
            slow)  pri=0; shift;;
            -O)    opt=-O; shift;;
            index) index_only=1; shift;;
            *)     break;;
        esac
    done
    local name=$1
    shift
    if [ -n "$only" ] && [ "$name" != "$only" ]; then return 0; fi
    if [ "$index_only" -eq 1 ] && [ "$emit_db" -eq 0 ]; then return 0; fi
    ran=$((ran + 1))

    # Absolute paths: sourcekit-lsp ignores `directory` for relative arguments and indexes nothing.
    if [ "$emit_db" -eq 1 ]; then
        local sources=()
        for source in "$@" "Tests/$name.swift"; do sources+=("$PWD/$source"); done
        [ "$ran" -gt 1 ] && printf ',' >> "$DB"
        printf '{"directory":"%s","command":"swiftc -swift-version 6 -sdk %s' \
            "$PWD" "$(xcrun --show-sdk-path --sdk macosx)" >> "$DB"
        printf ' %s' "${sources[@]}" >> "$DB"
        # Only `Tests/` files: `.compile` is last-wins, so a shipped source keeps the app's command.
        local claimed=""
        for source in "${sources[@]}"; do
            case "$source" in *"/Tests/"*) claimed="$claimed${claimed:+,}\"$source\"";; esac
        done
        printf '","files":[%s]}' "$claimed" >> "$DB"
        return 0
    fi

    # xargs splits the queue on whitespace, so no harness source path may contain a space.
    printf '%s %s %s %s\n' "$pri" "$name" "$opt" "$*" >> "$QUEUE"
}

L=Tinycast/Features/Launcher/Model
PI=Tinycast/Features/PackageInstall
run PackageInstallTests    $L/SearchRelevance.swift $L/ScriptRomanization.swift \
                           $L/LauncherMatch.swift $PI/Model/*.swift
run CaskIndexStoreTests    $L/SearchRelevance.swift $L/ScriptRomanization.swift \
                           $L/LauncherMatch.swift $PI/Model/*.swift $PI/Service/CaskAPI.swift \
                           $PI/Service/CaskIndexStore.swift
run PackageInstallServiceTests $L/SearchRelevance.swift $L/ScriptRomanization.swift \
                           $L/LauncherMatch.swift $PI/Model/*.swift $PI/Service/CaskAPI.swift \
                           $PI/Service/HomebrewEnvironment.swift $PI/Service/CaskInstaller.swift \
                           $PI/Service/InstallVerifier.swift Tinycast/Features/Updates/Service/BundleSignature.swift \
                           Tinycast/Platform/PseudoTerminal.swift Tinycast/Platform/ProcessExit.swift \
                           Tinycast/Features/CustomCommands/Service/ShellCommandRunner.swift
run PackageInstallCoordinatorTests $L/SearchRelevance.swift $L/ScriptRomanization.swift \
                           $L/LauncherMatch.swift $PI/Model/*.swift $PI/Service/CaskAPI.swift \
                           $PI/Service/CaskIndexStore.swift $PI/Service/HomebrewEnvironment.swift \
                           $PI/Service/CaskInstaller.swift $PI/Service/InstallVerifier.swift \
                           $PI/Settings/PackageInstallSettingsStore.swift $PI/UI/PackageInstallCoordinator.swift \
                           Tinycast/Features/Updates/Service/BundleSignature.swift Tinycast/Platform/Signposts.swift \
                           Tinycast/Platform/PseudoTerminal.swift Tinycast/Platform/ProcessExit.swift \
                           Tinycast/Features/CustomCommands/Service/ShellCommandRunner.swift
WS=Tinycast/Features/WebSearch
run WebSearchTests         $WS/Model/*.swift $WS/Service/WebSearchProvider.swift
run WebSearchSessionTests  $WS/Model/*.swift $WS/Service/*.swift Tinycast/Platform/Signposts.swift
run WebSearchSettingsTests $WS/Model/*.swift $WS/Service/*.swift $WS/Settings/WebSearchSettingsStore.swift \
                           Tinycast/Platform/KeychainSecretStore.swift Tinycast/Platform/Signposts.swift
run WebSearchCoordinatorTests $WS/Model/*.swift $WS/Service/*.swift $WS/Settings/WebSearchSettingsStore.swift \
                              $WS/UI/WebSearchCoordinator.swift Tinycast/Platform/KeychainSecretStore.swift \
                              Tinycast/Platform/Signposts.swift
PASTEBOARD_SUPPORT="Tinycast/Platform/QuickLookPolicy.swift \
                    Tinycast/Features/TextInjection/Service/PasteboardCaptureControlling.swift"
run StagedImageClipboardTests $PASTEBOARD_SUPPORT Tinycast/Features/Clipboard/Model/ClipboardStore.swift \
                             Tinycast/Features/Clipboard/Model/ClipboardFilter.swift \
                             Tinycast/Features/Clipboard/Model/ClipboardFileKind.swift \
                             Tinycast/Features/Clipboard/Model/ColorValue.swift \
                             Tinycast/Features/Clipboard/Model/ColorFormat.swift \
                             Tinycast/Features/Clipboard/Model/ColorSpaces.swift \
                             Tinycast/Features/Clipboard/Service/ClipboardManager.swift \
                             Tinycast/Platform/Images/ImageDerivative.swift \
                             Tinycast/Platform/NotificationToken.swift Tinycast/Platform/PasteboardFiles.swift
run LookTests              Tinycast/Features/Look/Model/*.swift \
                           Tinycast/Features/Calendar/Model/EventDraft.swift \
                           Tinycast/Features/AI/Model/AITool.swift Tinycast/Features/AI/Model/JSONValue.swift
run LookCodexEndpointTests Tinycast/Features/Look/Model/LookCodexEndpoint.swift \
                           Tinycast/Features/AI/Model/JSONValue.swift
run LookCaptureTests       Tinycast/Features/Look/Model/*.swift \
                           Tinycast/Features/Look/Service/ScreenCapturer.swift \
                           Tinycast/Features/Look/Service/ScreenRecordingPermission.swift \
                           Tinycast/Features/AI/Model/AIRequest.swift Tinycast/Features/AI/Model/AITool.swift \
                           Tinycast/Features/AI/Model/JSONValue.swift
run LookToolServerTests    Tinycast/Features/Look/Model/LookTool.swift Tinycast/Features/Look/Model/LookActionURL.swift \
                           Tinycast/Features/Look/Model/LookState.swift Tinycast/Features/Look/Model/LookSuggestion.swift \
                           Tinycast/Features/Look/Model/LookConfirmation.swift \
                           Tinycast/Features/Look/Model/LookCalendarReading.swift \
                           Tinycast/Features/Look/Service/LookToolServer.swift \
                           Tinycast/Features/AI/Model/AITool.swift Tinycast/Features/AI/Model/AIToolServer.swift \
                           Tinycast/Features/AI/Model/JSONValue.swift
run LookTurnsTests         $PASTEBOARD_SUPPORT Tinycast/Features/Look/Model/*.swift \
                           Tinycast/Features/Look/Service/LookTurns.swift Tinycast/Features/Look/Service/LookToolServer.swift \
                           Tinycast/Features/AI/Model/*.swift Tinycast/Features/AI/Service/AIProvider.swift \
                           Tinycast/Features/AI/Service/ChatGPTSubscriptionManager.swift \
                           Tinycast/Features/AI/Service/CodexAppServerClient.swift \
                           Tinycast/Features/AI/Service/CodexTurnRunner.swift Tinycast/Platform/CommandProbe.swift \
                           Tinycast/Features/Clipboard/Model/ClipboardStore.swift \
                           Tinycast/Features/Clipboard/Model/ClipboardFilter.swift \
                           Tinycast/Features/Clipboard/Model/ClipboardFileKind.swift \
                           Tinycast/Features/Clipboard/Model/ColorValue.swift \
                           Tinycast/Features/Clipboard/Model/ColorFormat.swift \
                           Tinycast/Features/Clipboard/Model/ColorSpaces.swift \
                           Tinycast/Features/Clipboard/Service/ClipboardManager.swift Tinycast/Features/Clipboard/Service/Paster.swift \
                           Tinycast/Features/TextInjection/Service/InjectableTextView.swift \
                           Tinycast/Features/TextInjection/Service/InjectionTarget.swift \
                           Tinycast/Platform/Images/ImageDerivative.swift Tinycast/Platform/PasteboardFiles.swift \
                           Tinycast/Platform/AppPaths.swift Tinycast/Platform/NotificationToken.swift \
                           Tinycast/Platform/ExecutableLocator.swift Tinycast/Platform/ProcessExit.swift
run LookCoordinatorTests   $PASTEBOARD_SUPPORT Tinycast/Features/Look/Model/*.swift \
                           Tinycast/Features/Calendar/Model/EventDraft.swift \
                           Tinycast/Features/Look/Service/*.swift \
                           Tinycast/Features/Look/Settings/LookSettingsStore.swift \
                           Tinycast/Features/Look/UI/LookCoordinator.swift \
                           Tinycast/Features/AI/Model/*.swift Tinycast/Features/AI/Service/AIProvider.swift \
                           Tinycast/Features/AI/Service/ChatGPTSubscriptionManager.swift \
                           Tinycast/Features/AI/Service/CodexAppServerClient.swift \
                           Tinycast/Features/AI/Service/CodexTurnRunner.swift Tinycast/Platform/CommandProbe.swift \
                           Tinycast/Features/Clipboard/Model/ClipboardStore.swift \
                           Tinycast/Features/Clipboard/Model/ClipboardFilter.swift \
                           Tinycast/Features/Clipboard/Model/ClipboardFileKind.swift \
                           Tinycast/Features/Clipboard/Model/ColorValue.swift \
                           Tinycast/Features/Clipboard/Model/ColorFormat.swift \
                           Tinycast/Features/Clipboard/Model/ColorSpaces.swift \
                           Tinycast/Features/Clipboard/Service/ClipboardManager.swift Tinycast/Features/Clipboard/Service/Paster.swift \
                           Tinycast/Features/TextInjection/Service/InjectableTextView.swift \
                           Tinycast/Features/TextInjection/Service/InjectionTarget.swift \
                           Tinycast/Platform/Images/ImageDerivative.swift Tinycast/Platform/PasteboardFiles.swift \
                           Tinycast/Platform/AppPaths.swift Tinycast/Platform/NotificationToken.swift \
                           Tinycast/Platform/ExecutableLocator.swift Tinycast/Platform/ProcessExit.swift \
                           Tinycast/Platform/FrontmostApp.swift \
                           Tinycast/Palette/PaletteState.swift Tinycast/Palette/PaletteMode.swift \
                           Tinycast/Features/Widgets/Model/WidgetLayout.swift \
                           Tinycast/Features/Settings/Model/SettingsFileJSON.swift \
                           Tinycast/Features/Settings/Model/SettingsFileValue.swift \
                           Tinycast/Palette/HoverArming.swift \
                           Tinycast/Features/Emoji/Model/EmojiCatalog.swift \
                           Tinycast/Features/FileSearch/Model/FileSearchFilter.swift \
                           Tinycast/Features/Quicklinks/Model/Quicklink.swift \
                           Tinycast/Features/Quicklinks/Model/QuicklinkDestination.swift \
                           Tinycast/Features/CustomCommands/Model/CustomCommand.swift \
                           Tinycast/Features/Snippets/Model/Snippet.swift \
                           Tinycast/Features/DeepLinks/Model/DeepLinkInput.swift \
                           Tinycast/Features/DeepLinks/Model/DeepLinkConsentPolicy.swift \
                           Tinycast/Features/Settings/SettingsTab.swift \
                           Tinycast/Features/Launcher/Model/CommandID.swift \
                           Tinycast/Features/HotKeys/Model/HotKeyAction.swift \
                           Tinycast/Features/QuickActions/Model/QuickAction.swift \
                           Tinycast/Features/QuickActions/Model/BuiltInQuickAction.swift \
                           Tinycast/Features/QuickActions/Model/CustomQuickAction.swift \
                           Tinycast/Features/SystemActions/Model/SystemAction.swift \
                           Tinycast/Features/WindowManagement/Model/WindowCommand.swift \
                           Tinycast/Features/WindowManagement/Model/WindowCycle.swift \
                           Tinycast/Features/WindowManagement/Model/WindowPlacementEngine.swift \
                           Tinycast/Features/WindowManagement/Model/WindowLayoutAnchor.swift \
                           Tinycast/Features/WindowManagement/Model/WindowLayoutDisplay.swift \
                           Tinycast/Features/WindowManagement/Model/WindowLayout.swift \
                           Tinycast/Features/WindowManagement/Model/WindowLayoutGeometry.swift \
                           Tinycast/Features/WindowManagement/Model/RoomLayoutKind.swift \
                           Tinycast/Features/WindowManagement/Model/RoomLayoutEngine.swift \
                           Tinycast/Features/WindowManagement/Model/RoomGrid.swift \
                           Tinycast/Features/WindowManagement/Model/RoomWindow.swift \
                           Tinycast/Features/WindowManagement/Model/Room.swift \
                           Tinycast/Features/WindowManagement/Model/CustomWindowSize.swift \
                           Tinycast/Platform/LocalizedResource.swift \
                           Tinycast/DesignSystem/IconTint.swift

if [ "$emit_db" -eq 0 ] && { [ -z "$only" ] || [ "$only" = "LookToolSpikeTests" ]; }; then
    node --test Scripts/fork/look-tool-spike/probe.test.mjs || exit 1
    [ "$only" = "LookToolSpikeTests" ] && exit 0
fi

if [ "$emit_db" -eq 1 ]; then
    printf ']\n' >> "$DB"
    [ -f .compile ] || echo '[]' > .compile
    node -e '
const fs = require("node:fs");
const [comp, db] = process.argv.slice(1);
const existing = JSON.parse(fs.readFileSync(comp, "utf8"));
const harnesses = JSON.parse(fs.readFileSync(db, "utf8"));
const kept = existing.filter((e) => !(e.files || []).some(
    (f) => f.includes("/Tests/") && !f.includes("/Tests/TinycastTests/")
));
fs.writeFileSync(comp, JSON.stringify([...kept, ...harnesses], null, 1));
console.log(harnesses.length + " harness entries indexed into .compile");
' .compile "$DB"
    exit 0
fi

if [ "$ran" -eq 0 ]; then
    echo "No harness named '$only'." >&2
    exit 2
fi

# `sort -s` is stable, so the slow harnesses lead and everything else keeps its declaration order.
JOBS="${TINYCAST_TEST_JOBS:-4}"
export TINYCAST_TEST_TIMEOUT="${TINYCAST_TEST_TIMEOUT:-300}"
started=$SECONDS

# Numbers each result, and names what is still running whenever the output goes quiet.
report() {
    local finished=0 line asked running file
    while :; do
        asked=$SECONDS
        if IFS= read -r -t 15 line; then
            case "$line" in
                "dispatch "*)
                    [ "$finished" -eq "$ran" ] || return 1
                    return "${line#dispatch }";;
            esac
            finished=$((finished + 1))
            printf '[%*d/%d] %s\n' "${#ran}" "$finished" "$ran" "$line"
            continue
        fi
        # Bash 3.2 returns the same status for a timeout and EOF; only EOF comes back at once.
        if [ $((SECONDS - asked)) -lt 10 ]; then return 1; fi
        running=""
        for file in "$BIN"/*.running; do
            [ -e "$file" ] && running="$running $(basename "$file" .running)"
        done
        printf '        \033[2mstill running after %ds:%s\033[0m\n' $((SECONDS - started)) "$running"
    done
}

dispatch() {
    [ -s "$1" ] || return 0
    sort -s -k1,1n "$1" | cut -d' ' -f2- | xargs -P "$2" -L1 "$SELF" --exec
}

# Without this the suite reports "all passed" whenever dispatch itself dies and no harness ran.
if ! {
    dispatch "$QUEUE" "$JOBS"
    echo "dispatch $?"
} | report; then
    echo "harness dispatch failed; no result below can be trusted" >&2
    exit 1
fi
elapsed=$((SECONDS - started))

# A compiler diagnostic is far longer than PIPE_BUF, so the workers log it and it is replayed here.
while read -r _ name _; do
    if [ -f "$BIN/$name.failed" ]; then failed+=("$name"); fi
done < "$QUEUE"

if [ ${#failed[@]} -gt 0 ]; then
    for name in "${failed[@]}"; do
        printf '\n\033[31m--- %s ---\033[0m\n' "$name"
        cat "$BIN/$name.log"
    done
    printf '\n\033[31mFAILED\033[0m  %d of %d harness(es) failed in %ds: %s\n' \
        "${#failed[@]}" "$ran" "$elapsed" "${failed[*]}" >&2
    exit 1
fi
printf '\n\033[32mPASSED\033[0m  All %d harness(es) passed in %ds.\n' "$ran" "$elapsed"

if [ -z "$only" ]; then
    xcodebuild test -project Tinycast.xcodeproj -scheme Tinycast \
        -destination "platform=macOS,arch=$(uname -m)" -derivedDataPath build/DerivedData \
        CODE_SIGNING_ALLOWED=NO
fi
