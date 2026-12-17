"""Final, conditional write of the dev source.json to R2.

usage: SIDELOAD_BUCKET=… R2_ENDPOINT=… python3 -I publish_source.py --generated source.generated.json \
         --key <prefix>/source.json
Re-reads the live source.json over S3 (same credentials as the upload, so no CDN cache), merges in the other
apps with make_source.keep_other_apps, and writes it with If-Match <etag> (If-None-Match * when there is no
live object). On a precondition failure it re-reads and retries, up to MAX_ATTEMPTS, then aborts.
"""
import argparse
import importlib.util
import json
import os
import subprocess
import sys
import tempfile
from pathlib import Path

_spec = importlib.util.spec_from_file_location("make_source", Path(__file__).resolve().parent / "make_source.py")
ms = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(ms)

MAX_ATTEMPTS = 3
GET_MISSING = ("NoSuchKey", "Not Found", "404")
PRECONDITION = ("PreconditionFailed", "412")


class Precondition(Exception):
    pass


def publish(generated, get, put, attempts=MAX_ATTEMPTS):
    """get() -> (live source or None, etag or None); put(source, etag) raises Precondition if the live object
    changed since get(). Returns the source written."""
    for _ in range(attempts):
        live, etag = get()
        merged = ms.keep_other_apps(generated, live)
        try:
            put(merged, etag)
            return merged
        except Precondition:
            continue
    raise ms.SourceError(f"the live dev source changed under us {attempts} times; nothing was overwritten, rerun the publish")


class S3Store:
    def __init__(self, bucket, key, endpoint, run=subprocess.run, scrub=()):
        self.bucket, self.key, self.endpoint, self.run, self.scrub = bucket, key, endpoint, run, scrub

    def _aws(self, *args):
        done = self.run(["aws", "s3api", *args, "--bucket", self.bucket, "--key", self.key, "--endpoint-url", self.endpoint],
                        env={**os.environ, "AWS_DEFAULT_REGION": "auto"}, capture_output=True, text=True)
        return done.returncode, done.stdout, self._clean(done.stderr)

    def _clean(self, text):
        for s in self.scrub:
            text = text.replace(s, "<redacted>")
        return text.strip()

    def get(self):
        with tempfile.TemporaryDirectory() as d:
            out = Path(d, "live.json")
            code, stdout, err = self._aws("get-object", str(out))
            if code:
                if any(m in err for m in GET_MISSING):
                    return None, None
                raise ms.SourceError(f"could not read the live dev source over S3: {err}")
            try:
                return json.loads(out.read_text()), json.loads(stdout)["ETag"]
            except (OSError, ValueError, KeyError) as e:
                raise ms.SourceError(f"could not parse the live dev source: {type(e).__name__}") from None

    def put(self, source, etag):
        with tempfile.TemporaryDirectory() as d:
            body = Path(d, "source.json")
            body.write_text(json.dumps(source, indent=2, ensure_ascii=False) + "\n")
            guard = ["--if-match", etag] if etag else ["--if-none-match", "*"]
            code, _, err = self._aws("put-object", "--body", str(body), "--content-type", "application/json",
                                     "--cache-control", "no-cache", *guard)
        if code and any(m in err for m in PRECONDITION):
            raise Precondition()
        if code:
            raise ms.SourceError(f"source.json upload failed: {err}")


def main(argv=None):
    ap = argparse.ArgumentParser()
    ap.add_argument("--generated", required=True, help="the unmerged (Appwright only) source")
    ap.add_argument("--key", required=True)
    args = ap.parse_args(argv)
    prefix = args.key.rpartition("/")[0]
    store = S3Store(os.environ["SIDELOAD_BUCKET"], args.key, os.environ["R2_ENDPOINT"], scrub=[prefix] if prefix else [])
    publish(json.loads(Path(args.generated).read_text()), store.get, store.put)
    print("uploaded <prefix>/source.json (conditional)")
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except ms.SourceError as e:
        print(f"publish-source: {e}", file=sys.stderr)
        sys.exit(2)
