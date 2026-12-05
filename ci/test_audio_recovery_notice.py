"""Keep an output restart failure separate from a denied audio session and stale callbacks."""
from pathlib import Path
import subprocess
import tempfile
import unittest


class AudioRecoveryNoticeTests(unittest.TestCase):
    def test_only_current_output_restart_results_reach_the_screen(self):
        source = Path(__file__).resolve().parents[1] / "unipad/Services/Audio/AudioSessionGate.swift"
        probe = r'''
import Foundation

final class Audio {
    enum Failure: Error { case refused }
    var running = false
    var activationAllowed = true
    var startAllowed = true
    var startsRendering = true
    var pending: [() -> Void] = []
    var events: [Bool] = []
    var hooks: AudioSessionGate.Hooks {
        .init(isEngineRunning: { self.running },
              activateSession: { if !self.activationAllowed { throw Failure.refused } },
              startEngine: {
                  if !self.startAllowed { throw Failure.refused }
                  self.running = self.startsRendering
              },
              runOffMain: { work, completion in self.pending.append { completion(work()) } })
    }
    func finish() { let work = pending; pending = []; work.forEach { $0() } }
}
var failures = 0
func check(_ condition: Bool, _ name: String) {
    print("\(condition ? "PASS" : "FAIL"): \(name)")
    if !condition { failures += 1 }
}
for scenario in ["session denied", "restart throws", "restart never renders"] {
    let audio = Audio()
    audio.activationAllowed = scenario != "session denied"
    audio.startAllowed = scenario != "restart throws"
    audio.startsRendering = scenario != "restart never renders"
    let gate = AudioSessionGate(hooks: audio.hooks)
    gate.onOutputRecovery = { audio.events.append($0) }
    gate.configurationChanged()
    audio.finish()
    check(audio.events == (scenario == "session denied" ? [] : [false]), scenario)
    audio.activationAllowed = true; audio.startAllowed = true; audio.startsRendering = true
    gate.configurationChanged()
    audio.finish()
    check(audio.events.last == true, "verified recovery clears the failure: \(scenario)")
}
let audio = Audio()
audio.startAllowed = false
let gate = AudioSessionGate(hooks: audio.hooks)
gate.onOutputRecovery = { audio.events.append($0) }
gate.configurationChanged()
gate.shutDown()
audio.finish()
check(audio.events.isEmpty, "closed engine ignores the old failure")
let interrupted = Audio()
let interruptionGate = AudioSessionGate(hooks: interrupted.hooks)
interruptionGate.onOutputRecovery = { interrupted.events.append($0) }
interruptionGate.interruptionBegan()
check(interrupted.events.isEmpty, "an interruption itself is not an output failure")
exit(failures == 0 ? 0 : 1)
'''
        with tempfile.TemporaryDirectory() as folder:
            folder = Path(folder)
            main, executable = folder / "main.swift", folder / "output-recovery"
            main.write_text(probe)
            compiled = subprocess.run(["xcrun", "swiftc", str(source), str(main), "-o", str(executable)],
                                      capture_output=True, text=True, timeout=120)
            self.assertEqual(compiled.returncode, 0, compiled.stdout + compiled.stderr)
            result = subprocess.run([str(executable)], capture_output=True, text=True, timeout=30)
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            print(result.stdout, end="")


if __name__ == "__main__":
    unittest.main()
