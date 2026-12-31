"""Stage the optional simulator lab in an isolated checkout, before XcodeGen."""
from pathlib import Path
p=Path("iOS/project.yml")
s=p.read_text(encoding="utf8")
def replace(before,after):
    global s
    if s.count(before)!=1:
        raise RuntimeError("Unexpected project template")
    s=s.replace(before,after)
replace("    sources:\n      - App\n", """    info:
      path: ASRLabInfo.plist
      properties:
        UIFileSharingEnabled: true
        LSSupportsOpeningDocumentsInPlace: true
    sources:
      - App
      - path: ASRLab
        excludes: ["ASR-NOTICES.txt"]
      - path: ASRLab/ASR-NOTICES.txt
        buildPhase: resources
      - path: Vendor/Speech.wav
        buildPhase: resources
      - path: Vendor/tiny-en.bin
        buildPhase: resources
""")
replace("      - package: GRDB","""      - framework: Vendor/whisper.framework
        embed: true
        codeSign: true
      - sdk: AudioToolbox.framework
      - sdk: CoreFoundation.framework
      - package: GRDB""")
replace("        INFOPLIST_KEY_CFBundleDisplayName: EchoMind",'''        INFOPLIST_KEY_CFBundleDisplayName: EchoMind
        SWIFT_ACTIVE_COMPILATION_CONDITIONS: "$(inherited) EM_ASR_LAB"
        SWIFT_OBJC_BRIDGING_HEADER: ASRLab/Bridge.h
        HEADER_SEARCH_PATHS: "$(inherited) $(SRCROOT)/Vendor/whisper.framework/Headers"
        FRAMEWORK_SEARCH_PATHS: "$(inherited) $(SRCROOT)/Vendor"
        LD_RUNPATH_SEARCH_PATHS: "$(inherited) @executable_path/Frameworks"''')
p.write_text(s,encoding="utf8")
