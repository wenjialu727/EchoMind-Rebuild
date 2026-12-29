"""Only retry the XCTest accessibility bootstrap fault before the first UI case."""
import re
import sys
from pathlib import Path


def startup_failure(log):
    return ("Executed 102 tests, with 0 failures" in log
            and "EchoUITests-Runner" in log
            and "Failed to initialize for UI testing" in log
            and "Timed out waiting for AX loaded notification" in log
            and not re.search(r"Test Case .*?(?:EchoUITests|LaunchTests| failed \()", log)
            and not re.search(r"Executed \d+ tests?, with [1-9]", log))


if __name__ == "__main__":
    sys.exit(0 if startup_failure(Path(sys.argv[1]).read_text(encoding="utf8",errors="replace")) else 1)
