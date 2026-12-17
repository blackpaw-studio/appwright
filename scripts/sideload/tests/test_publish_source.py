import importlib.util
import json
import pathlib
import unittest

SPEC = importlib.util.spec_from_file_location(
    "publish_source", pathlib.Path(__file__).resolve().parents[1] / "publish_source.py")
ps = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(ps)
ms = ps.ms

APP = {"bundleIdentifier": "a", "name": "Appwright"}
OTHER = {"bundleIdentifier": "o", "name": "Ouroboros"}


def src(*apps):
    return {"apps": list(apps), "news": []}


class FakeObject:
    """An R2 object with etag semantics; `racers` are mutations that land between our get and put."""
    def __init__(self, live, racers=()):
        self.live, self.version, self.racers, self.puts = live, 1, list(racers), 0

    def get(self):
        return (self.live, f"v{self.version}") if self.live is not None else (None, None)

    def put(self, source, etag):
        if self.racers:
            self.live, self.version = self.racers.pop(0), self.version + 1
        current = f"v{self.version}" if self.live is not None else None
        if etag != current:
            raise ps.Precondition()
        self.live, self.version, self.puts = source, self.version + 1, self.puts + 1


class Publish(unittest.TestCase):
    def test_merges_other_apps_from_the_late_read(self):
        obj = FakeObject(src(APP))
        obj.live = src(APP, OTHER)   # Ouroboros published after the preflight
        ps.publish(src(APP), obj.get, obj.put)
        self.assertEqual(obj.live["apps"], [APP, OTHER])

    def test_first_publish_writes_when_nothing_is_live(self):
        obj = FakeObject(None)
        ps.publish(src(APP), obj.get, obj.put)
        self.assertEqual(obj.live["apps"], [APP])

    def test_a_concurrent_write_is_retried_and_merged_not_lost(self):
        obj = FakeObject(src(APP), racers=[src(APP, OTHER)])
        ps.publish(src(APP), obj.get, obj.put)
        self.assertEqual(obj.live["apps"], [APP, OTHER])

    def test_aborts_after_bounded_retries_without_overwriting(self):
        racers = [src(APP, {"bundleIdentifier": f"x{i}"}) for i in range(5)]
        obj = FakeObject(src(APP), racers=racers)
        with self.assertRaises(ms.SourceError):
            ps.publish(src(APP), obj.get, obj.put)
        self.assertEqual(obj.puts, 0)
        self.assertEqual(len(obj.racers), 2)   # exactly 3 attempts


class R:
    def __init__(self, code=0, out="", err=""):
        self.returncode, self.stdout, self.stderr = code, out, err


class S3Store(unittest.TestCase):
    def store(self, results):
        calls = []
        def run(cmd, **kw):
            calls.append(cmd)
            r = results.pop(0)
            if callable(r):
                r = r(cmd)
            return r
        return ps.S3Store("b", "pre/source.json", "https://e", run=run, scrub=["pre"]), calls

    def test_put_is_conditional_on_the_etag(self):
        s, calls = self.store([R()])
        s.put(src(APP), '"abc"')
        self.assertEqual(calls[0][calls[0].index("--if-match") + 1], '"abc"')
        self.assertNotIn("--if-none-match", calls[0])

    def test_put_with_no_live_object_uses_if_none_match_star(self):
        s, calls = self.store([R()])
        s.put(src(APP), None)
        self.assertEqual(calls[0][calls[0].index("--if-none-match") + 1], "*")

    def test_precondition_failure_is_distinguished_from_other_errors(self):
        s, _ = self.store([R(1, err="An error occurred (PreconditionFailed) when calling PutObject")])
        with self.assertRaises(ps.Precondition):
            s.put(src(APP), '"abc"')
        s, _ = self.store([R(1, err="AccessDenied pre/source.json")])
        with self.assertRaises(ms.SourceError) as cm:
            s.put(src(APP), '"abc"')
        self.assertNotIn("pre/", str(cm.exception))

    def test_get_missing_object_is_none(self):
        s, _ = self.store([R(254, err="An error occurred (NoSuchKey) when calling GetObject")])
        self.assertEqual(s.get(), (None, None))

    def test_get_other_error_aborts(self):
        s, _ = self.store([R(1, err="AccessDenied")])
        with self.assertRaises(ms.SourceError):
            s.get()

    def test_get_returns_body_and_etag(self):
        def write(cmd):
            pathlib.Path(cmd[cmd.index("get-object") + 1]).write_text(json.dumps(src(APP)))
            return R(0, json.dumps({"ETag": '"e1"'}))
        s, _ = self.store([write])
        self.assertEqual(s.get(), (src(APP), '"e1"'))


if __name__ == "__main__":
    unittest.main()
