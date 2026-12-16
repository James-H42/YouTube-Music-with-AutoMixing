# AutoMix for every style — progress log (resume point)

## Session 3 (2026-11-21, from about 16:30 UK): the owner's listening test

The owner played a 16-song sequence and reported: most mixes worked; stems found the vocals in
Mama's Boyfriend → So Fresh, So Clean and Brain Rot → Otonoke; some stem transitions had vocal
bleed; the saved custom transitions were accidental clicks (reset and ignore); Start Radio queued
only the song; Autoplay (switched on) added nothing. Asked: fix without asking, then write a guide
for merging with the UI and system branch.

Done, uncommitted, all described in `docs/AUTOMIX_BRANCH_MERGE_GUIDE.md` (causes, fixes, checks):
- Radio and Autoplay: `playRadio` independent of Autoplay, queue generations, counterpart
  de-duplication; the owner's stored `autoplay` was 0 (set to 1); `AppPaths.settings` keeps test
  runs out of the app's preferences.
- Queue order: Autoplay's songs ordered after a waiting Play Next song; Add to Queue before them.
- Stems: separated ahead and cached, late stems from the deck's read position, EQ bass fallback,
  vocals out on the beat before the incoming vocals, re-separation when a mix point moves.
- Custom transitions: owner's `mixes.json` cleared (backup beside it); `owner-mixes.tsv` renamed
  `owner-mixes.IGNORE-misclicks.tsv` and dropped from `Tools/run_audits.sh` and the docs.
- Checks: featuretest 38, radiotest 12 (live), approved plans identical (10 pairs, plain and
  stems), playnexttest and videomixtest only the 4 known label failures (same as before), stem
  transitions in time and late, stemtest PASS, `--vocalresidue` on 6 songs. `dist/` rebuilt.

## Session 2 (2026-11-21, from 10:50 UK): reference mixes, then redevelopment

**Owner's instructions (11:27):**
- Finish the reference-mix research and guide (`docs/AUTOMIX_REFERENCE_MIXES.md`).
- Then redevelop and improve the ML-based AutoMix following the guide, and train on the gathered
  properties if common ones exist.
- Priority of evidence: known common mixes, sample mixes and DJ sets first; the owner's mix log
  from 2026-11-21 second.
- Free choice of model architecture, as many training cycles as needed. Don't overfit.
- **Copy the previous AutoMix system before overwriting it.** Done:
  `.source-backup-automix-2026-11-21/` holds Mix/, the audit and probe files, main.swift,
  Models/, Tools/, the 05:50 release binary and `uncommitted-vs-HEAD.patch`.
- If usage runs out before 15:50, save state and continue after 15:51. A one-shot session
  cron fires at 15:52 to resume from here.
- The owner is away until about 14:00 UK and can't decide anything before then. Never commit.

**12:00 addition:** the owner asked for research on Kano's STEM Player and for stems to be
adapted into AutoMix's decisions if they help (bass and drum swaps between tracks).

### Final state (about 13:40): finished, waiting for the owner's listening
- **Final build:** `/tmp/claude/mbuild/release/Metrolist` and `dist/Metrolist.app` (216 MB,
  both models). The 05:50 app is kept as `dist/.Metrolist-previous-1795267048.app`.
- **Results against the 05:50 build** (`Tools/ml/data/audit-results/final2` against `narrow`):
  - Approved plans byte-identical. Owner placement 19/20/21 of 21, unchanged.
  - featuretest 32 PASS. playnexttest and videomixtest pass in full. They briefly failed when
    the record guess was gated; it is ungated again.
  - 200 random style pairs: "Sample match" 33 → 6 %, fades 24 → 14 %, synced 74 → 81 %,
    stretches over 12 % 35 → 42 %.
  - Play history: sample claims 24 → 6 %, fades 13 → 10 %, synced 83 → 86 %.
  - With `--stems`: 162 of 200 plans use stems.
- **Not solved:** Jazzy Jeff's DJ-proven sample pairs still mostly fade (4 of 6). The detector
  can't find chopped soul samples. Next would be onset-based or stem-based matching.
- **For the owner:** listen with "Mix with stems" on and off; decide whether "Tempo match" stays;
  hear the 12–20 % ramps.

### State at 13:45 (supersedes the 12:20 list below)
- **Built, in the worktree and uncommitted:**
  - Learned `SampleGate` (v1), plus "Tempo match" (`MixReason.tempo`) for matches the gate rejects.
  - Tempo ramps for 12–20 % gaps, offered only when nothing lines up at the other tempo.
  - Learned `MixSequencer` weights (v2).
  - `StemSeparator` (HT-Demucs Core ML, `Models/HTDemucs.mlpackage`, git-ignored), the deck
    `StemMix`, `MixEngine.prepareStems` with the vocal decision on the stems,
    `MixPlanner.withStems`, and the `mixStems` setting with its Settings toggle.
  - `--stemtest`, `--mixaudit --stems/--features/--augment/--no-gate/--ramp`,
    `--mixtest --stems --lead`.
  - Rounding fix in `OpusReader`'s seek trim.
  - `make-dist.sh` bundles the stem model.
- **Verified:**
  - Approved plans are byte-identical. Owner placement is 19/20/21 of 21, the same as the 05:50
    build. `--featuretest` passes (32 checks).
  - Stems: Core ML against PyTorch 115–122 dB, aligned with playback at lag 0 (28–41 dB), deck
    removal checked, and a real muted transition with stems ready 15 s ahead.
- **Results** are in `Tools/ml/data/audit-results/{gate-v1,gate-tempo,final,stems,tests}`. The
  baseline is `narrow`.
- **Still to do:** the final audits and the play-next and video-mix suites (running), the dist
  build, and the report to the owner.

### Resume point (12:20)
1. **Done: guide and data.**
   - `docs/AUTOMIX_REFERENCE_MIXES.md` (with a .gitignore exception).
   - `Tools/groundtruth/`: reference-mixes.tsv, reference-overrides.tsv, spotify-mixed-by.tsv,
     mix-albums.tsv.
   - Tool: `Tools/ml/reference_mixes.py`. Raw data is in `Tools/ml/data/reference/`. MixesDB
     histories are in the session scratchpad and can be re-fetched with
     `reference_mixes.py mixesdb`.
2. **Downloads:**
   - `refhome-a` (curated) is done. Pairs: `data/reference/curated-pairs.tsv`.
   - `refhome-b` (Spotify) and `refhome-c` (albums) are running; logs are `resolve-b.txt` and
     `resolve-c.txt`.
3. **Done: learned sample gate.**
   - `SampleEvidence` and `SampleGate` in MixPlanner.swift. Training is `Tools/ml/train_gate.py`
     with features from `--mixaudit --features` and `--augment`; the data is in
     `Tools/ml/data/gate/`.
   - The model is v1: held-out AUC 0.710 against the old rule's 0.650. At 8 % false detections it
     catches 41 % of real other-speed samples. The old rule fired on 70 % of negatives.
   - A same-speed gate was tried and isn't better than the current plans, so it stays unchanged.
   - The build is in `/tmp/claude/mbuild/release/Metrolist`. Audits are running into
     `Tools/ml/data/audit-results/gate-v1/`. `--no-gate` gives the old rule for comparison.
4. **Sequencer:** `Tools/ml/train_sequencer.py` (conditional logit on DJ sequences) is written.
   Rerun it when B and C finish, then port it to `MixSequencer.fit` only if it beats the hand-set
   fit on held-out sequences.
5. **Stems:**
   - Research done: Mosaikbox (ISMIR 2024) rules, Kano STEM Player, DJ apps.
   - `Tools/ml/.venv-stems` has torch 2.7, demucs 4.0.1 and coremltools 9.
   - `Tools/ml/stems_probe.py` is running: per-beat stem levels into `Tools/ml/data/stems/`.
   - Next: measure the vocal heuristic against the vocal stem, and clashes in current plans.
     Then convert HT-Demucs to Core ML with the STFT in Swift, add stem lanes to MixEngine, and
     add the Mosaikbox rules to the planner.

Plan: `~/.claude/plans/fully-understand-and-analyse-radiant-fountain-of-fcb0a577-c885-4437-bc95-d4a777383998.md`
Worktree: `.claude/worktrees/automix-all-styles`, branch `claude/automix-all-styles`, based on `dev`. Nothing is committed.
Test home: `METROLIST_HOME=/tmp/claude/styleshome` (an APFS clone of mixhome plus 105 fetched songs). Builds and runs need the sandbox off.
Owner: away until 7am UK on 2026-11-21. Work without asking; if something should be done, do it. Never commit.
Scratch: the session's scratchpad folder. The baseline binary and TSVs are in `scratchpad/baseline/`.

## Done
- **P0 tools:**
  - `--mixaudit` (`App/MixAudit.swift`): per-group plan statistics plus an independent kick check.
  - `--analysisaudit` and `--dumppcm` (`App/AnalysisAudit.swift`).
  - `Mix/AudioDecode.swift`: decodes to 22.05 kHz.
  - `Tools/groundtruth/groups.csv`: 7 groups plus the 32 test.csv songs.
- **Python:** `Tools/ml` venv (torch 2.15, MPS) with beat_this @b95c8ab, and `silver.py`, which writes the silver labels.
- **Baseline (frozen binary `scratchpad/baseline/Metrolist-baseline`):**
  - approved.tsv and groups.tsv. Groups.tsv was taken before the 105 songs were fetched; re-run the baseline binary for a like-for-like comparison.
  - About 36 % of pairs in every group get an unlinked "Sample match" and 40 % a stretch above 12 %.
  - The kick check flagged J-pop 5/11 and vocaloid 8/12 pairs.
  - 7 of 10 approved pairs exit inside a sung line, so a hard vocal-exit rule was dropped.
- **P1.1:** fold-aware bar mapping in `structural()`, `lyrical()` and `beatMatched()`. The approved pairs are unchanged.
- **Audio:** 198 WAV files dumped to `Tools/ml/data/wav`.

## Done since (about 02:00, 21 Nov)
- **Silver labels:** 198 files in `Tools/groundtruth/silver` (Beat This! final0). The v6 scores against them are in `scratchpad/baseline/analysis_v6.txt`:
  - Vocaloid tempo is right for only 46 %; many songs are read at ½ or ⅔ tempo.
  - Downbeat F is low in every group; electronic scores 0.155 because four-on-the-floor bar phase is arbitrary.
- **Common mixes:** `Tools/groundtruth/common-mixes.tsv` (38 sample pairs and blends). The songs were fetched; the log is `Tools/ml/data/common-resolve.txt`, with `--analyze` now printing `[id]`.
  - The owner's sets are in `Tools/ml/data/owner-mixes.tsv` (21 hand-edited transitions, used as gold) and `history-pairs.tsv` (242 pairs). Run them with `--mixaudit --pairs-file F`.
  - `samples.json` in styleshome is merged, with mixhome's entries winning.
- **External beat grids:** `TrackAnalyzer.Grid`, `METROLIST_BEATGRIDS=dir`, `TrackAnalysis.barStarts` and `beatSource`. Bars and section boundaries now follow `barLines`, and `structural()` requires bars of 4 beats.
  - Approved pairs are verified identical without grids.
- **Core ML conversion works:**
  - Use `Tools/ml/.venv-convert` (torch 2.7) and run `convert.py`; the result is in `data/models-test`. The changes that made it work: torch.export, a SumHead patch and removing alias nodes.
  - `Mix/BeatModel.swift` is written (log-mel, chunking, peaks) but **not built or wired in yet**.

## Done since (about 04:50)
- **Crash fixed:** the last bar's span in `sectionBoundaries` was wrong. Found from `~/Library/Logs/DiagnosticReports/Metrolist-*.ips`; lldb hangs here, so don't use it.
- **Reference BPMs:** recomputed by a line fit (`relabel.py`). With reference grids supplied, the analysis follows them (beat and downbeat F ≈ 1).
- **Core ML model shipped in `Models/`:** small0 fp32, 10 MB, plus its MIT licence.
  - Use `convert.py` with `skip_const_by_size`; otherwise the output is 1 GB.
  - `--beatmodeltest` passes on 6 songs with F = 1.000, at about 3 s per song. fp16 was 5× slower, so it isn't used.
- **The model is wired into `TrackAnalyzer.analyze(file:videoId:)`:**
  - The continuity guard keeps DSP beats when they agree with the model's (95 % both ways); the model then adds only bar lines.
  - `beatConfidence` stays from DSP.
  - `TrackAnalysis.currentVersion` is now 7.
- **Model comparison:** small0 against final0 gives beat F 0.95 and downbeat F 0.90 overall; vocaloid is 0.91 and 0.85. final0 is a possible upgrade.
- **Sample-gate knobs** (defaults unchanged): `MixPlanner.unlinkedStretchStandout`, `unlinkedStretchLatestEntry` and `unlinkedRecordGuess`, set through `--mixaudit --standout x --latest-entry s --no-record-guess`.
  - True samples without links score 4.7σ (P.Y.T. → Good Life), 5.8σ (HBFS → Stronger) and 4.2σ (Move On Up → Touch The Sky).
  - 65 of 69 unlinked sample plans come from the harmony stretch path.
- **`make-dist.sh`** bundles `Models/` into `Contents/Resources/Models`.
- **`Tools/ml/README.md`** and `Tools/run_audits.sh` are written.
- **Audits running:** `scratchpad/before` (baseline binary), `dsp` (new build with the model off, home styleshome-dsp) and `after` (model, home styleshome-model, binary `scratchpad/Metrolist-model`). Each finishes with a `DONE` file.

## Final state (05:55, 21 Nov)
- **Shipped rule (`TrackAnalysis.swift`):** the model only corrects a 2:3 or 3:2 pulse error by retracking at the model's beat length, and only if the result lands on the model's beats.
  - The first two attempts were measured and rejected:
    - Full grid replacement: 6 approved plans changed and fades went from 24 to 32 %.
    - Pulse, octave and phase fusion: history fades went from 12 to 24 %.
- **Results** (in `Tools/ml/data/audit-results/{before,dsp,narrow}`):
  - Approved pairs are identical. The common-mixes set is identical.
  - Group totals are identical: 74 % synced, 24 % fades. In vocaloid, unlinked samples fell from 44 to 32 %, stretches over 12 % from 44 to 36 %, and the median entry from 9.1 to 2.0 s. One electronic pair went from sync to fade (Lemon Jelly Elements, whose tempo was corrected from 91.5 to about 143).
  - Owner placement went from 20 to 19 of 21: 第六感 → mosi mosi?, whose grid was corrected. The custom plan still plays as saved, because the engine uses only the plan's periods.
  - History: synced stays at 83 %, fades went from 12 to 13 %.
  - Analysis: vocaloid tempo right went from 46 to 56 %, and overall beat F from 0.796 to 0.814.
- **Sample gates:** measured and left at the old defaults. Stricter settings meant more fades: 38–40 % at 5.5–6σ, and a 4-point sync drop with a 45 s entry cap.
- **Tests:** `--featuretest` all pass. `--playnexttest` has 3 failures and `--videomixtest` 1; these are the known label baseline failures. Run in `/tmp/claude/mixhome-v7`.
- **Builds:** `dist/Metrolist.app` was built in the worktree with the model bundled, and the packaged binary passes `--beatmodeltest`.
- **Guide:** `docs/PROJECT_GUIDE.md` was updated in the worktree copy only. The session can't write to the main checkout, so copy it over.

## Open bug (fixed)
- The grid experiment (`METROLIST_HOME=/tmp/claude/styleshome-grid METROLIST_BEATGRIDS=Tools/groundtruth/silver --analysisaudit ...`) crashes with "Index out of range".
  - Suspects in `TrackAnalysis.analyze` when a grid is supplied: beats past the song's last frame, or `beats[(count/8)..<(count*7/8)]` for `bpm`.
  - The likeliest are per-beat feature loops reaching `frameRange` and `span` beyond `frameCount`. Also check `barStarts` against `beatCount`.

## Next
1. Run `silver.py` on the WAVs into `Tools/groundtruth/silver/`, then run `--analysisaudit` for the v6 baseline per group.
2. P1.2: sample gates. Calibrate, then check the approved pairs and the group audit.
3. P2 analysis v7: tempo octave plus phase, bar lines per section, meter, local tempo, keeping `analyzeV6`.
4. Then the ML gate, P3 (Core ML), P5, P6.
5. **The owner's added request:** build a "common mixes" dataset (famous sample pairs and DJ transitions, such as P.Y.T. → Good Life) and test and improve on it.
6. Before 7am: update `docs/PROJECT_GUIDE.md` in the **main** checkout, rebuild dist in the worktree, and write a summary.
