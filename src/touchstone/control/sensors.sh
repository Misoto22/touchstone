# Says what the sensors of a Mac say, which takes several seconds. Elsewhere it says nothing.
# SiliconScope reads them without being root. Its last sample is the one that counts.
scope=/Applications/SiliconScope.app/Contents/MacOS/sscope-cli
if [ -x "$scope" ]; then "$scope" 2>/dev/null | grep '^#[0-9]' | tail -1; fi
