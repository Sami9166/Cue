# SDD ledger — plan: docs/superpowers/plans/2026-12-01-cue-part1-import-reading.md
Spec: docs/superpowers/specs/2026-12-01-cue-design.md
Ruling: no git, no commits — user said "깃은 아직 하지 말고" — review package is the file tree, not a diff; nothing is revertible by git.
Pre-flight: T5 consumes AiCharacter (assignSpeakers) but T6 defines it — Ruling: create lib/ai/analyzer.dart with AiCharacter in T5; T6 extends the file — cost if wrong: none.
Pre-flight: T7 consumes T3/T4 extractors, T5 Boundary/assignSpeakers, T6 SceneAnalyzer, T2 createScript — names match.
Pre-flight: T9 setSpeaker reuses assignSpeakers label rule via Character.labels -> AiCharacter — consistent.
Task 2: Ruling: MemoryStore bundles MemoryScriptRepository/MemoryAnnotationRepository (store.scripts/store.annotations) — one shared map set, providers expose the two interfaces — none.
Task 2: Ruling: createScript sets hideMine=true when any character isMine — prototype default, spec silent — user toggles it off.
Task 2: Ruling: removed template test/widget_test.dart (references template MyApp) — none.
Task 2: complete (no commits, tests: flutter test test/data/memory_store_test.dart → 6/6 pass)
Task 3: Ruling: added lib/import/extract/xml_paragraphs.dart (shared zip/XML walk for DOCX+HWPX) — DRY — none.
Task 3: Ruling: hwp.dart/pdf.dart created as stubs throwing `unsupported` so extractorFor compiles; Task 4 replaces them test-first — if Task 4 is blocked, HWP/PDF show "지원하지 않는 형식".
Task 3: complete (no commits, tests: flutter test test/import/extract_test.dart → 10/10 pass)
Task 5: Ruling: a label ending in a letter/digit (e.g. `지호`) matches a line only when followed by whitespace — keeps `지호가 웃는다` a direction — `지호 웃으며 나간다` (direction) reads as 지호's line; user fixes by long-press.
Task 5: Ruling: cue paragraphs get bodyStart = text.length (no spoken body) — none.
Task 5: complete (no commits, tests: flutter test test/speakers test/scenes → 19/19 pass)
Task 6: Ruling: chunk candidates sized by characters then verified/halved with countTokens; if a lone paragraph+context is over budget the context is dropped before throwing — keeps the 2-paragraph overlap best-effort — boundary detection near huge paragraphs may lose context.
Task 6: Ruling: AiResponseException lives in analyzer.dart (shared by validate and Gemini parsing) — none.
Task 6: complete (no commits, tests: flutter test test/ai test/speakers → 19/19 pass)
--- 새 PC (2026-12-01 오후) ---
Env: Flutter 3.50.1 = C:\Users\shkim\Documents\Codex\2026-12-01\x20\work\flutter-sdk (PATH), JDK 17, Rust + android targets, VS 2022 BuildTools C++, Android SDK %LOCALAPPDATA%\Android\Sdk (platform 36, build-tools 36.1.0, NDK 28.2.13676358, cmake 3.22.1, emulator, AVD cue_api36). SDK license: user said "동의했어" in chat; Android CLI wrote licenses/android-sdk-license during install.
Task 7: Ruling: file_picker 13 removed FilePicker.platform/withData — use static FilePicker.pickFiles + PlatformFile.readAsBytes — none.
Task 7: Ruling: lib/main.dart was still the Flutter template counter app — replaced with ProviderScope(CueApp) — none.
Task 7: complete (tests: flutter test test/import test/ui/import_flow_test.dart → 21/21)
Task 8: Ruling: read-side FutureProviders in lib/data/queries.dart + refreshData(ref) after every write (instead of a stream API on the repository) — keeps the repository interface unchanged for the user's SQLite code — none.
Task 8: Ruling: AI later run (인물 없는 대본) lives in ResceneScreen(ai: true): characters are saved as soon as the result validates, scene proposal opens for confirmation; "편집 전으로 되돌리기" resets to the AI proposal — part 1 has no takes, so the takes branch of design 5.2 is not built yet.
Task 8: Ruling: records view mode in shared_preferences key records.byScript; 1부 has no 테이크 tab — none.
Task 8: complete (tests: test/ui/script_screen_test.dart, rescene_screen_test.dart, library_records_test.dart; full suite 70/70)
Task 9: Ruling: each paragraph is one SelectableText whose text is exactly Paragraph.text, so selection offsets are the stored UTF-16 offsets; the memo icon sits outside the text (a WidgetSpan would shift offsets).
Task 9: Ruling: SelectableText swallows long-press for word selection, so "화자 고치기" is a context-menu item (long press → 화자 고치기); masked lines open the sheet directly on long press.
Task 9: Ruling: taps on highlights/memos are detected from the collapsed tap selection (onSelectionChanged then onTap) — tapping the very same offset twice in a row may not re-fire on some platforms.
Task 9: complete (tests: test/reading/reading_test.dart, test/ui/reading_screen_test.dart → 11/11). Manual emulator check not done yet.
Task 4 (PDF): complete — PdfExtractor via pdfrx loadSearchText per page; host test injects pdfrx_engine pdfrxInitialize (tests: test/import/pdf_extract_test.dart → 3/3).
Task 4 (HWP): HwpExtractor written (Rhwp.open → export hwpx → HwpxExtractor; error text with password/encrypt/암호 → encrypted, else corrupt). integration_test/hwp_android_test.dart extended. Emulator run pending — first APK build (debug, android-x64) in progress.
Part 2 plan: docs/superpowers/plans/2026-12-01-cue-part2-shooting.md — user chose Kotlin MediaStore channel CueMedia (no gal, no share_plus).
--- 이동 (2026-12-01 저녁) ---
Moved: project F:\Cue; tools F:\dev\{flutter,android-sdk,android-avd,gradle,pub-cache,rustup,cargo} with user env vars ANDROID_HOME, ANDROID_AVD_HOME, GRADLE_USER_HOME, PUB_CACHE, RUSTUP_HOME, CARGO_HOME and PATH.
Task 1/4 (HWP gate): PASS on emulator cue_api36 (integration_test/hwp_android_test.dart 3/3). Ruling: flutter_rhwp vendored to third_party/flutter_rhwp with cargokit patched (ExecOperations for Gradle 9; regex for "android-37.0") — see CUE_PATCH.md — drop when upstream fixes it.
Ruling: compileSdk 37 (permission_handler_android 14 requires it).
Ruling: import finish rebuilds the stack as /library + push, so system back never exits the app (memory store would lose everything).
--- 2부 ---
Task 11: complete (TakeRepository + memory impl + SqliteTakeRepository skeleton; ScriptSummary.takeCount; test/data/take_store_test.dart).
Task 12: complete — CueMedia.kt channel cue/media: saveVideo (MediaStore Movies/Cue, " (n)" names, returns the name MediaStore really used), exists (SecurityException = present), durationMs, delete (createDeleteRequest on 30+), share (ACTION_SEND). File work runs on a background executor. integration_test/media_android_test.dart PASS.
Task 13-17: complete — camera (landscape, permissions incl. storage on <=9, 3 s countdown, stop only, reminders, lifecycle stop → save), save (TakeSaver: file first then record, retry record only), takes list, review (+ 지금 시점 at exact player position, best, share, delete with gallery checkbox), compare (marks, one clock, drift resync 150 ms, stall → explicit "cannot play both" message).
Task 18: complete — records 테이크 tab + video notes in 메모 tab, home recent take + 이 씬 촬영하기, delete dialogs with "갤러리 영상도 지우기", scene merge moves takes, AI later run with takes keeps scenes.
Review: one fresh-context review (17 findings); fixed all high/medium and low 13-17. Not fixed: #12 moveTakes + replaceScenes are two calls, not one transaction (document for SQLite).
Emulator walkthrough (2026-12-01 18:28): import TXT → AI(fake) → cast → reading (hide/highlight/memo) → camera → save to Movies/Cue → takes → review → compare. Screenshots: docs/screenshots/.
Known limits: emulator has no audio device, so two videos cannot play at once there (app shows the error); verify compare on a real phone. Firebase (Task 10) not connected — AI is the fake analyzer. Storage is in memory until the user's SQLite.
--- 디자인 (2026-12-01 밤) ---
User: screens must look like prototype/index.html "똑같이", without explanatory helper copy; bundle cue-sans.
Ruling: cue-sans.ttf = Noto Sans KR variable (SIL OFL) → assets/fonts/CueSans.ttf, used for all UI and script text (prototype does the same); weights via FontVariation('wght') in cue() (lib/app/theme.dart).
Ruling: prototype line icons as SVG strings (lib/ui/common/cue_icon.dart, flutter_svg); Material widgets replaced by prototype components in lib/ui/common/widgets.dart (CueBar, CueButton, FootBar, CueField, CueSwitch, sheets, DashedBox/DashedRule, covers).
Ruling: removed helper sentences (hint paragraphs, mode note, "대본과 연습 기록은 이 기기에 보관해요", "영상은 갤러리 › Movies/Cue…", cast/export hints). Kept spec-required notices: AI 전송 안내, 분석 취소 안내.
Ruling: after saving a take, go to its review (prototype saveTake → review); default take name uses the scene name before its first comma.
Reading: speaker column (52px) + body; SelectableText shows only the body, offsets + bodyStart; dark selection bar (형광펜/메모/화자 고치기/취소).
Verified on emulator (screenshots docs/screenshots/cue-portrait.png, cue-landscape.png). Tests 104/104.
--- 홈·문구·마무리 (2026-12-02 새벽) ---
Home has three states (lib/ui/home/home_screen.dart): 처음 (no script: big card + 파일에서/붙여넣기 tiles), 쉬는 기간 (no script opened/added in 14 days, recentWindow), 연습 중 (carousel of up to 3 recent scripts, 이어 읽기 + 촬영하기 on each card, small "새 대본 올리기" row, 최근 노트). Illustrations are PNGs rendered from docs/design/home-mockups-2.html into assets/illustrations/.
Copy pass (docs/design/copy-review.md): 가져오기 → 올리기 ("올려주세요" written without a space by user request); no middle dots anywhere; josa helper lib/app/josa.dart; review screen titled 모니터링; 기록 tab renamed 노트; scene rows show the scene's cast with my role in green; scanned-PDF button hidden until Task 10 (scannedPdfReady).
Ruling: saving a take returns to the take list (overrides the earlier "go to review" ruling); camera opened from the list carries ?list=1 so save pops back, otherwise it replaces with the list.
Camera countdown is 3/5/10 s, tapped on the rail, kept in shared_preferences camera.countdown. 노트 tab groups by day (오늘/어제/날짜) by default, or by script.
AI loading screen: big title on top, script illustration floating over a shadow, no steps.
App icon + splash: the Cue. wordmark in Noto Serif Bold Italic (assets/fonts/CueSerif-BoldItalic.ttf, OFL, pulled from the Android system image) on white; adaptive icon, legacy icons, Android 12 splash (values-v31) and pre-12 launch_background. CueLogo uses the same bundled font.
Onboarding: 4 pages on first launch (upload, reading, takes, 노트), each a real emulator screen (assets/onboarding/, cropped from 1080x2400 captures) in a phone frame with one callout card, title and one line, like the reference the user sent (lib/ui/onboarding/onboarding_screen.dart, flag onboarding.done read in main()). "이어읽기" written without a space.
Verified on emulator: paste upload → AI (fake) → scenes → role → reading; camera 5 s timer → save → back to list; splash, onboarding, launcher icon. Tests 107/107.
Still open: Task 10 Firebase/Gemini, user's SQLite, real-phone check (compare playback, file picker), review #12 (moveTakes + replaceScenes not one transaction).
--- 시마이 (2026-12-02) ---
User removed the AI cancel notice ("취소해도 이미 보낸 본문은…") from both AI screens.
Tests cut from 107 to 35 by user request: kept data-safety tests (offsets, boundaries, take saving order, cascading deletes, extraction, speaker assignment) and one import flow test; UI tests that pinned wording went to the Recycle Bin (test/ui/library_records, onboarding, reading_screen, rescene_screen, script_screen, takes_screen, test/ai/fake_analyzer). The trimmed suite has not been run (user said not to run tests).
--- SQLite 연결 (2026-12-02) ---
Ruling: the owner writes SQL only, in lib/data/sqlite/sql.dart (schemaVersion, createTables, migrations, and one string per query with its params order and required result columns documented). Claude wrote the Dart around it: sqlite/database.dart (open cue.db, PRAGMA foreign_keys = ON, onCreate/onUpgrade from sql.dart, cueNow monotonic clock) and sqlite/sqlite_repositories.dart (runs the statements, maps rows, same validation as the memory store, transactions for create/delete/replaceScenes/replaceCharacters/setMyRoles). Storage switch: useSqlite in lib/data/providers.dart (false until the SQL is written). An empty slot stops with its name. replaceScenes updates kept scenes in place and deletes only removed ones (so takes are not cascaded away). sqflite ^2.4.6 and path ^1.9.1 added.
--- 기기 안 대본 분석 실험 (2026-12-02) ---
User wants no script data to leave the phone. Chosen: statistical on-device parser, candidates confirmed by the person (no silent mapping). lib/parse/script_parser.dart: scene heading styles (S#, #, 씬, 막/장, INT/EXT, "1. 장소 / 낮", "장소 (밤)"), strongest style wins; cast from speaker marks counted over the script (likely = 2+ strong marks, possible = once or plain-space form, left unticked); PDF page numbers and running headers as noise; title page lines ignored. lib/speakers/speaker_assigner.dart now: speech blocks after a name-alone line continue until a "…다." direction, another label or a stop; parenthetical lines stay in the block; cut-off lines (no closing punctuation) carry to the next paragraph; exactOnly labels; stops (scene starts, noise).
Experiment: dart run tool/parse_experiment/run.dart [-v] over 9 format samples + 4 held-out hard samples: all scenes found; every recurring character ticked; one-line characters and no-delimiter formats come as unticked candidates; no wrong candidates. Samples are synthetic: needs real scripts. Not wired into the upload flow yet.
--- 결정 (2026-12-02) ---
User decided: keep characters (an actor can take several roles; roles stay changeable). Use cloud Gemini for scene/character analysis (Task 10) and remove the in-app AI send notice (check screen box and the confirm sheet before a later AI run are gone). The statistical parser stays in lib/parse/ (not wired in). ML Kit Korean text recognition (on-device) is agreed for scanned PDFs and photos of paper scripts, replacing "Gemini로 글자 읽기". Still to decide: Gemini Developer API (paid) vs Vertex AI backend.
--- 통계 vs AI 비교 (2026-12-02) ---
Eval set (local only, build/eval, not in the project): 4 broadcast drama scripts from CJ ENM's 2018 O'PEN drama book PDF (pdftotext, 150 lines each), 3 public-domain plays from Wikisource (병자삼인, 규한, 제석), 2 audition-style monologues cut from them. Truth labeled per line by Claude (H / C:name / L:name / -; jumbled PDF rows marked ? and not scored). Tools: tool/parse_experiment/eval.dart (stats | score), build/eval/tools/*.py.
Result, dialogue-line recall / precision: stats auto 68% / 91%; stats with the person ticking the right names 92% / 95% (0% on monologues: no "all mine" mode); AI stand-in (Claude Sonnet, per-line labeling, same rubric) 100% / 100%. Scene headings: all 100%. Stats misses on broadcast PDFs: continuation lines (17), directions starting with a name (17 false), page-break continuations (4).
Caveats: truth and AI are both Claude (shared judgment), the AI got the rubric, Gemini Flash may do worse; the app's current AI design (labels + assignSpeakers) differs from per-line labeling. Next: run real Gemini into build/eval/pred_gemini once Firebase is connected.
--- 대사 고르기 재설계 (2026-12-03) ---
User decided: no AI, no Firebase, no roles or characters. The on-device parser splits scenes; the person picks the lines to practice per scene (one paragraph per pick, long-press drag picks a range). Removed lib/ai, lib/speakers, cast/analyzing/scanned_pdf screens and their tests (Recycle Bin); firebase_core and firebase_ai out of pubspec.
Reading (lib/ui/reading/reading_screen.dart): 고르기 in the bar opens pick mode (대사 고르기 N줄, 비우기, 완료, chips "<이름> 대사 전부" from speakerNames/linesOf and 전부, unpicked text dimmed). Picked lines get a lime underline after the speaker label. 대사 가리기 masks only the speech of picked lines, lime line under the mask. 이전 씬 / 다음 씬 at the end of the text.
Takes: before shooting, an 이번 테이크 대사 sheet (대사 바꾸기 opens the reader in pick mode, 촬영). Each take keeps lineIds as a snapshot; 모니터링 side panel has tabs 대사 N and 영상 메모 N; take rows show "대사 2, 메모 1".
Free shooting: camera button on home → /shoot, countdown 바로/3/5/10, default name 연습_MM월DD일_NN (lib/shoot/take_names.dart freeTakeName), 저장하고 보내기 saves and shares; free takes show as 자유 촬영 in 노트.
OCR: ML Kit Korean text recognition on-device (lib/import/extract/ocr.dart). Scanned PDFs fall through to it automatically; photos (jpg/png/webp/heic) picked together become one upload item. Not yet tried on a real scan or photo.
Verified on emulator: paste → 씬 나누기 → reader → pick by chip → 대사 가리기 → take sheet → 3 s take → take list "대사 2" → 모니터링 tabs; free take from home → 연습_12월03일_01 → 노트 테이크 "자유 촬영". analyze clean (infos only); debug APK builds. Tests rewritten to compile, not run.
Still open: drag-pick and OCR not exercised on the emulator; onboarding screenshots may show the old cast UI; mask box is tall at line height 1.85.
