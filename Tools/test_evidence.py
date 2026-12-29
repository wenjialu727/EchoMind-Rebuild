import unittest
from pathlib import Path
import tempfile
import json
from verify_evidence import collect_screens
from verify_evidence import check_results


class EvidenceTests(unittest.TestCase):
    def setUp(self):
        self.summary = {"result": "Passed", "passedTests": 111, "failedTests": 0, "skippedTests": 0}
        names = [f"testW{i:02d}Rule()" for i in range(1, 17)]
        names += ["testFourTabsAndReturn()", "testBundleResourcesAndCore()", "testTabOrderAndReviewProjection()"]
        names += ["testLongArticleAndHistoricalMarks", "testEnglishBoundaries", "testLookupForms", "testMigrationRejectsUnknownHistory", "testMissingOrCorruptStoreIsNotReset", "testFailedMigrationPreservesOriginal", "testLastSlotAndRollback", "testRealDictionary", "testLongTextReflow"]
        names += ["testCropAndRetry","testSeekGeneration","testProxyPrivacy","testProxyBudgetAndMapping","testProxyLifecycle","testVisionPrintedEnglish","testLocalPlayer","testProxyIsolation","testVoiceActions"]
        names += ["testInstallDecision","testInterruptedInstall","testSharedDailyCounts","testLedgerDay","testPublishedStoreReopen","testPartialReadRecovery","testDamagedSchemaPreserved"]
        names += ["testImportBounds","testGeneratedTitle","testTextMatch","testPasteSelection","testImportReplay","testDraftConflict","testDuplicateConfirmation","testImportFailureRecovery"]
        names += ["testRepeatedContext","testSentenceProtection","testReadingOffsets","testLookupGuard","testPositionAndUndo","testSampleAtomic","testSensesAndOrigins","testFrozenHistory","testDictionaryFailureFallback"]
        names += ["testMoveSharedOrigin","testPauseAndErase","testListeningCopy","testDueThenFive","testRecallRestoration","testCivilBoundary","testSettlementRollback","testD114Correction","testLastSlot","testMaterialAnchorUniqueness","testScanTransformRoundTrip","testScanIdentityRejectsStaleResults","testPhotoCommitAndCleanup","testPhotoRollbackAndLostSource","testRevisionPreservesContext","testMaterialCompletionUndo","testConsentPersistence","testRevokeFailureStopsSending","testAdviceCardIsolation"]
        names += ["testDeepSeekLiveIsolation","testDeepSeekConsumeOnce","testBYOKSystemKeychain","testBYOKKeychainLifecycle","testBYOKCredentialFailure","testAdviceFailure","testSystemPhotoImport","testD114LearningJourney","testAudioResourceSelection","testLibraryFilterAndImportRoute","testRecentResumeByIdentity","testReliableProgressOnly","testDraftClearRollbackAndDiscard","testImageEditorToVisionToReopen","testPhotoReplacementAfterMissingFile","testCancelledScanCannotOverwriteReopenedDraft","testLibraryProjectionUsesCurrentVersion","testOccurrenceMoveChoices","testReviewSourceAfterDeletion"]
        names += [f"testExtra{i}()" for i in range(12)]
        self.cases = [{"name": n, "nodeType": "Test Case", "result": "Passed"} for n in names]
        self.tree = {"testNodes": [{"children": self.cases}]}

    def test_sprint(self):
        for idx in range(61,99):
            case = self.cases[idx]
            self.cases[idx] = dict(case,name="unrelated")
            with self.assertRaises(ValueError):
                check_results(self.summary,self.tree)
            self.cases[idx] = case

    def test_learning(self):
        self.cases[60]["name"] = "unrelated"
        with self.assertRaises(ValueError):
            check_results(self.summary, self.tree)

    def test_s11(self):
        self.cases[50]["name"] = "unrelated"
        with self.assertRaises(ValueError):
            check_results(self.summary, self.tree)

    def test_s10(self):
        self.cases[43]["name"] = "unrelated"
        with self.assertRaises(ValueError):
            check_results(self.summary, self.tree)

    def test_s02(self):
        self.cases[33]["name"] = "unrelated"
        with self.assertRaises(ValueError):
            check_results(self.summary, self.tree)

    def test_s01(self):
        self.cases[26]["name"] = "unrelated"
        with self.assertRaises(ValueError):
            check_results(self.summary, self.tree)

    def test_complete(self):
        check_results(self.summary, self.tree)

    def test_false_green(self):
        for field, value in [("result","Failed"), ("passedTests",0), ("skippedTests",1)]:
            with self.assertRaises(ValueError):
                check_results(dict(self.summary, **{field: value}), self.tree)

    def test_missing_or_duplicate(self):
        self.cases[1] = self.cases[0]
        with self.assertRaises(ValueError):
            check_results(self.summary, self.tree)

    def test_named_captures(self):
        with tempfile.TemporaryDirectory() as root:
            base = Path(root)
            manifest = []
            labels = ["01-today","02-settings","03-library","04-words","05-review","06-reading","07-printed","08-text","09-imported","10-lookup","11-card","12-origin","13-listening","14-prompt","15-feedback","16-results","17-advice","18-ocr","19-shore","20-money","21-senses","22-choice","23-wrong","24-correction","25-dual","26-return","27-device","28-licenses","29-system","30-calibration","31-reopened","32-consent","33-shoreai","34-manual","35-moneyai","36-revoke","37-revoked","38-failure","39-recovery","40-byok"]
            for i, label in enumerate(labels):
                name = f"{i}.png"
                (base / name).write_bytes(b"\x89PNG\r\n\x1a\n")
                manifest.append(dict(exportedFileName=name, suggestedHumanReadableName=label))
            path = base / "manifest.json"
            path.write_text(json.dumps(manifest))
            collect_screens(base, base / "out")
            self.assertEqual(len(list((base / "out").glob("*.png"))), 40)
            path.write_text(json.dumps(manifest[:-1]))
            with self.assertRaises(ValueError):
                collect_screens(base, base / "out")

    def test_failed_case(self):
        self.cases[-1]["result"] = "Failed"
        with self.assertRaises(ValueError):
            check_results(self.summary, self.tree)


if __name__ == "__main__":
    unittest.main()
