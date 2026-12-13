from importlib.machinery import SourceFileLoader
from importlib.util import module_from_spec, spec_from_loader
from pathlib import Path
import tempfile
import unittest
from unittest.mock import Mock, patch


loader = SourceFileLoader("benchmark_runner", str(Path(__file__).with_name("run")))
runner = module_from_spec(spec_from_loader(loader.name, loader))
loader.exec_module(runner)


def immediate_wait(action, description, seconds):
    result = action()
    if not result:
        raise RuntimeError(f"Timed out waiting for {description}.")
    return result


class ScrollTests(unittest.TestCase):
    def measure(self, startup, during, exit_status=None):
        with tempfile.TemporaryDirectory() as directory:
            profile = Path(directory)
            capture = Mock()
            capture.poll.return_value = None

            def launch(_, *, stdout, stderr):
                stdout.write(startup)
                stdout.flush()
                return capture

            def scroll_report(*args, **kwargs):
                with (profile / "frames.log").open("a") as log:
                    log.write(during)
                capture.poll.return_value = exit_status
                return 100, 200, 240

            with (
                patch.object(runner.subprocess, "Popen", side_effect=launch),
                patch.object(runner, "stop"),
                patch.object(runner.time, "sleep"),
                patch.object(runner, "os", Mock()),
                patch.object(runner, "report", side_effect=scroll_report),
                patch.object(runner, "wait_for", side_effect=immediate_wait),
            ):
                return runner.scroll(profile, profile, 1, 2, 3, 4)

    def test_ready_then_capture_fails_before_workload(self):
        result = self.measure("ready\nunavailable stream stopped\n", "")
        self.assertEqual(result, {"unavailable": "stream stopped"})

    def test_capture_fails_during_workload(self):
        result = self.measure("ready\nframe 80\n", "frame 120\nunavailable stream stopped\n")
        self.assertEqual(result, {"unavailable": "stream stopped"})

    def test_capture_process_exits_during_workload_without_error_message(self):
        result = self.measure("ready\nframe 80\n", "frame 120\n", exit_status=0)
        self.assertEqual(result, {"unavailable": "capture process exited with status 0"})

    def test_capture_stops_delivering_samples_during_workload(self):
        result = self.measure("ready\nframe 80\n", "frame 120\n")
        self.assertEqual(result, {"unavailable": "Timed out waiting for capture through the end of the scroll workload."})

    def test_capture_starts_after_workload_begins(self):
        result = self.measure("ready\nframe 105\n", "frame 120\nsample 210\n")
        self.assertEqual(result, {"unavailable": "capture did not cover the start of the scroll workload"})

    def test_capture_counts_only_changed_frames_during_workload(self):
        result = self.measure("ready\nframe 80\n", "sample 110\nframe 120\nframe 190\nframe 210\n")
        self.assertEqual(result["changed_frame_intervals_ms"], [70 / 1e6])
        self.assertEqual(result["changed_frames_per_second"], 2 * 1e9 / 100)

    def test_healthy_unchanged_capture_is_a_numeric_sample(self):
        result = self.measure("ready\nframe 80\n", "sample 120\nsample 210\n")
        self.assertEqual(result["changed_frame_intervals_ms"], [])
        self.assertEqual(result["changed_frames_per_second"], 0)


class KeyTests(unittest.TestCase):
    def test_missing_key_window_never_arms_pty_and_is_unavailable(self):
        with (
            patch.object(runner, "os", Mock()) as fake_os,
            patch.object(runner, "read_message", return_value=["unavailable"]),
            patch.object(runner, "wait_for", side_effect=immediate_wait),
        ):
            result = runner.key_samples(Path("."), "Smoosh", 1, (2, 3, 4, 5))
        fake_os.write.assert_called_once_with(4, b"r")
        self.assertEqual(result, {
            "mode": "AppKit sendEvent",
            "samples_ms": [],
            "failed": 0,
            "unavailable": "Timed out waiting for an owned AppKit key window.",
        })

    def test_dispatched_key_without_delivery_counts_as_a_failure(self):
        with (
            patch.object(runner, "os", Mock()),
            patch.object(runner, "read_message", side_effect=[["ready"], ["100"]]),
            patch.object(runner, "report", return_value=(0,)),
            patch.object(runner, "KEY_COUNT", 1),
        ):
            result = runner.key_samples(Path("."), "Smoosh", 1, (2, 3, 4, 5))
        self.assertEqual(result, {"mode": "AppKit sendEvent", "samples_ms": [], "failed": 1})


if __name__ == "__main__":
    unittest.main()
