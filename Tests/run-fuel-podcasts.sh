#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cp Shared/*.json Shared/*.tsv Shared/*.txt "$work/"
cp Tests/fuel-podcasts.swift "$work/main.swift"
# Compile the production parser without the iOS app's Store extension.
sed '/^extension Store/,$d' App/PodcastRefresh.swift > "$work/Feed.swift"
swiftc -module-cache-path "${TMPDIR:-/tmp}/ontrack-swift-cache" -enable-bare-slash-regex \
  Shared/{PersonalConfig,ITEPlan,HabitRamp,CriticalCareReading,CheckoffSync,GuidelineChecklist,Models,EchoBoardPlan,EchoLibrary,Pregnancy,GestationSizes,FamilyMirror,GrowthTimelapse,Fuel,Training,Curriculum,SpeakCourse,ExerciseLog,LiftGuidance,BeginnerProgram,PodcastStudy,Podcasts,PodcastTranscript,Reminders}.swift \
  App/NutritionLabel.swift "$work/Feed.swift" "$work/main.swift" -o "$work/check"
"$work/check"
