#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
APP="$HOME/Applications/JarvisPublic.app"
BUILD="$PWD/build/Jarvis.app"
mkdir -p "$BUILD/Contents/MacOS" "$BUILD/Contents/Resources" "$HOME/Applications"
cp Info.plist "$BUILD/Contents/"
/usr/bin/swiftc -j 4 -swift-version 5 -parse-as-library -target arm64-apple-macosx26.0 Jarvis.swift WindowVision.swift WindowControl.swift StudySession.swift Agenda.swift StudyPlanner.swift StudyTimer.swift IntentRouter.swift Workflow.swift LocalDocuments.swift WebNavigation.swift PersonalMemory.swift CommandPlanner.swift CommandLanguage.swift Dialogue.swift ReadingContext.swift PlannerTests.swift GoalPlanner.swift FocusReview.swift GoalTests.swift Identity.swift Aura.swift Sidebar.swift Conversation.swift Workspace.swift Preview.swift Execution.swift ReadingPlan.swift ExecutionTests.swift ChromeAccess.swift ChromeGoal.swift ChromeTests.swift ChromeSession.swift ChromeSheet.swift Inquiry.swift InquiryRoute.swift InquirySources.swift InquiryTests.swift InquiryViews.swift -o "$BUILD/Contents/MacOS/Jarvis"
/usr/bin/codesign --force --sign - "$BUILD"
"$BUILD/Contents/MacOS/Jarvis" --make-chrome-sample
ICONSET="$PWD/build/Jarvis.iconset"
"$BUILD/Contents/MacOS/Jarvis" --make-icon "$ICONSET"
/usr/bin/iconutil -c icns -o "$BUILD/Contents/Resources/Jarvis.icns" "$ICONSET"
/usr/bin/codesign --force --sign - "$BUILD"
/usr/bin/codesign --verify --deep --strict "$BUILD"
"$BUILD/Contents/MacOS/Jarvis" --self-test
for test in execution-flow goal-flow planner-flow memory-flow document-flow workflow-flow intent-flow study-timer-flow web-flow web-smoke inquiry; do
    "$BUILD/Contents/MacOS/Jarvis" "--$test-test"
done
if [[ "${1:-}" == "--check" ]]; then echo "Checked build only"; exit 0; fi
if [[ -e "$APP" && ! -f "$APP/Contents/Resources/JarvisProjectMarker" ]]; then echo "Existing app not owned by project. Stop."; exit 1; fi
touch "$BUILD/Contents/Resources/JarvisProjectMarker"
/usr/bin/codesign --force --sign - "$BUILD"
/usr/bin/ditto "$BUILD" "$APP"
/usr/bin/codesign --verify --deep --strict "$APP"
echo "Installed $APP"
