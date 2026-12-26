#!/bin/sh
# Builds the new AutoMix planner on its own, against the app's analysis and plan types.
cd "$(dirname "$0")" || exit 1
S=../../Sources/Metrolist
OUT=${1:-/tmp/claude/automix}
TMP=${TMPDIR:-/tmp}/automix-build
mkdir -p "$TMP"
# FileByteSource shares its file with the downloader, which needs the rest of the app.
awk '/Downloads an audio stream sequentially/{exit} {print}' $S/Playback/MediaStore.swift | grep -v "import Observation" > "$TMP/FileByteSource.swift"
swiftc -O -module-cache-path "$TMP/modules" -o "$OUT" *.swift "$TMP/FileByteSource.swift" \
  $S/Mix/AutoMixer.swift $S/Mix/AutoMixerWeights.swift $S/Mix/TrackAnalysis.swift $S/Mix/MixPlan.swift $S/Mix/BeatModel.swift $S/Mix/ModelHolder.swift \
  $S/Mix/AudioDecode.swift $S/App/AppPaths.swift $S/Playback/OpusDecoder.swift $S/Playback/WebMDemuxer.swift
