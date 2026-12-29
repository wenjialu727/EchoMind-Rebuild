"""Fail closed on missing XCTest cases or incomplete UI evidence."""
import json
from pathlib import Path
import re
import shutil
import sys


def nodes(value):
    if isinstance(value, dict):
        yield value
        for child in value.values():
            yield from nodes(child)
    elif isinstance(value, list):
        for child in value:
            yield from nodes(child)


def check_results(summary, tree):
    if (summary.get("result") != "Passed" or summary.get("failedTests") != 0
            or summary.get("skippedTests") != 0 or summary.get("passedTests", 0) < 111):
        raise ValueError("Expected at least 111 tests including S60")
    cases = [x for x in nodes(tree) if x.get("nodeType") == "Test Case"]
    if len(cases) != summary["passedTests"] or any(c.get("result") != "Passed" for c in cases):
        raise ValueError("Test tree does not match the summary")
    names = [c["name"].split("(")[0] for c in cases]
    ids = sorted(m[1] for name in names if (m := re.search(r"testW(\d\d)", name)))
    if ids != [f"{i:02d}" for i in range(1, 17)]:
        raise ValueError("Missing or repeated W case")
    for name in ("testDeepSeekLiveIsolation","testDeepSeekConsumeOnce","testBYOKSystemKeychain","testBYOKKeychainLifecycle","testBYOKCredentialFailure","testAdviceFailure","testSystemPhotoImport","testD114LearningJourney","testAudioResourceSelection","testLibraryFilterAndImportRoute","testRecentResumeByIdentity","testReliableProgressOnly","testDraftClearRollbackAndDiscard","testImageEditorToVisionToReopen","testPhotoReplacementAfterMissingFile","testCancelledScanCannotOverwriteReopenedDraft","testLibraryProjectionUsesCurrentVersion","testOccurrenceMoveChoices","testReviewSourceAfterDeletion",
                 "testMoveSharedOrigin","testPauseAndErase","testListeningCopy","testDueThenFive","testRecallRestoration","testCivilBoundary","testSettlementRollback","testD114Correction","testLastSlot","testMaterialAnchorUniqueness","testScanTransformRoundTrip","testScanIdentityRejectsStaleResults","testPhotoCommitAndCleanup","testPhotoRollbackAndLostSource","testRevisionPreservesContext","testMaterialCompletionUndo","testConsentPersistence","testRevokeFailureStopsSending","testAdviceCardIsolation",
                 "testRepeatedContext","testSentenceProtection","testReadingOffsets","testLookupGuard","testPositionAndUndo","testSampleAtomic","testSensesAndOrigins","testFrozenHistory","testDictionaryFailureFallback",
                 "testImportBounds","testGeneratedTitle","testTextMatch","testPasteSelection","testImportReplay","testDraftConflict","testDuplicateConfirmation","testImportFailureRecovery",
                 "testInstallDecision","testInterruptedInstall","testSharedDailyCounts","testLedgerDay","testPublishedStoreReopen","testPartialReadRecovery","testDamagedSchemaPreserved",
                 "testCropAndRetry","testSeekGeneration","testProxyPrivacy","testProxyBudgetAndMapping","testProxyLifecycle","testVisionPrintedEnglish","testLocalPlayer","testProxyIsolation","testVoiceActions",
                 "testLongArticleAndHistoricalMarks", "testEnglishBoundaries", "testLookupForms", "testMigrationRejectsUnknownHistory", "testMissingOrCorruptStoreIsNotReset", "testFailedMigrationPreservesOriginal", "testLastSlotAndRollback", "testRealDictionary", "testLongTextReflow", "testFourTabsAndReturn", "testBundleResourcesAndCore", "testTabOrderAndReviewProjection"):
        if sum(n.endswith(name) for n in names) != 1:
            raise ValueError(f"Expected one {name}")


SCREENS = ("01-today", "02-settings", "03-library", "04-words", "05-review", "06-reading", "07-printed", "08-text", "09-imported", "10-lookup", "11-card", "12-origin", "13-listening", "14-prompt", "15-feedback", "16-results", "17-advice", "18-ocr","19-shore","20-money","21-senses","22-choice","23-wrong","24-correction","25-dual","26-return","27-device","28-licenses","29-system","30-calibration","31-reopened","32-consent","33-shoreai","34-manual","35-moneyai","36-revoke","37-revoked","38-failure","39-recovery","40-byok")


def collect_screens(attachments, destination, labels=SCREENS):
    manifest = json.loads((attachments / "manifest.json").read_text(encoding="utf-8"))
    destination.mkdir(exist_ok=True)
    files = set()
    for label in labels:
        entries = [n for n in nodes(manifest) if "exportedFileName" in n and
                   any(label in str(n.get(k, "")) for k in ("suggestedHumanReadableName", "name", "exportedFileName"))]
        if len(entries) != 1:
            raise ValueError(f"Missing or duplicate capture: {label}")
        source = (attachments / entries[0]["exportedFileName"]).resolve()
        if source.parent != attachments.resolve() or source in files:
            raise ValueError("Unsafe or reused attachment")
        with source.open("rb") as image:
            if image.read(8) != b"\x89PNG\r\n\x1a\n":
                raise ValueError("Invalid PNG attachment")
        files.add(source)
        shutil.copyfile(source, destination / (label + ".png"))


if __name__ == "__main__":
    evidence, attachments = map(Path, sys.argv[1:])
    check_results(*(json.loads((evidence / name).read_text(encoding="utf-8"))
                    for name in ("summary.json", "tests.json")))
    collect_screens(attachments, evidence / "screens")
