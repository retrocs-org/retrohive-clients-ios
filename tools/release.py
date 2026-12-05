#!/usr/bin/env python3
"""Build, verify, prepare and publish one RetroHive repository's release.

The same file ships in every RetroHive repository. What differs between them -
the artifact name, where the version is declared, which checks must pass, any
built artifact such as an APK - lives in tools/release.json beside this file.

    python3 tools/release.py plan
    python3 tools/release.py build
    python3 tools/release.py check
    python3 tools/release.py prepare
    python3 tools/release.py publish --to github --confirm-publish

    python3 tools/release.py set-version 1.1.0
    python3 tools/release.py bump-build

Adapted from the AmiNotis release tool; see RELEASE-LICENSE.txt.
"""
import argparse
import fnmatch
import gzip
import hashlib
import io
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tarfile
import tempfile
import zipfile

sys.dont_write_bytecode = True
from release_providers import GitHub, ReleaseError, atomic_json  # noqa: E402

ROOT = Path(__file__).resolve().parent.parent
CONFIG = json.loads((ROOT / "tools" / "release.json").read_text(encoding="utf-8"))
NAME = CONFIG["name"]
TITLE = CONFIG.get("title", NAME)
GITHUB = CONFIG["github"]
GITHUB_GIT = CONFIG.get("github_git") or "git@github.com:" + GITHUB.split("github.com/", 1)[1] + ".git"
BRANCH = CONFIG.get("branch", "main")
BUILD_FILE = CONFIG.get("build_file", "BUILD")
MANIFEST = "build-manifest.json"
# Never part of a release, whatever .gitignore says: these hold credentials or
# one instance's state. A release that would contain one stops instead.
FORBIDDEN = {"src/config.local.php", ".update-token", ".env", "install.json",
             "local.properties", *CONFIG.get("forbidden", [])}
ALWAYS_SKIPPED = {".git", "__pycache__", ".DS_Store"}
ROOT_SKIPPED = {"dist"}  # this tool's own output, at the top only
# Archives are reproducible: fixed timestamps, owners and order, so the same
# tree always gives the same digests. 1980 is the earliest a ZIP can express.
EPOCH = int(os.environ.get("SOURCE_DATE_EPOCH", "315532800"))


def run(*arguments, cwd=ROOT, capture=False, env=None):
    return subprocess.run(arguments, cwd=cwd, check=True, text=True, env=env,
                          stdout=subprocess.PIPE if capture else None).stdout


def version():
    value = (ROOT / "VERSION").read_text(encoding="utf-8").strip()
    if not re.fullmatch(r"[0-9]+\.[0-9]+\.[0-9]+", value):
        raise ValueError("VERSION must be MAJOR.MINOR.PATCH")
    return value


def build_number():
    path = ROOT / BUILD_FILE
    value = path.read_text(encoding="utf-8").strip() if path.is_file() else ""
    if not value.isdigit():
        raise ValueError(f"{BUILD_FILE} must hold a whole number")
    return int(value)


def declared_versions():
    """Every place the version is written down, and what each one says."""
    found = {}
    for entry in CONFIG.get("version_files", []):
        text = (ROOT / entry["path"]).read_text(encoding="utf-8")
        matches = re.findall(entry["pattern"], text, re.M)
        if len(matches) != 1:
            raise ValueError(f"Expected one version declaration in {entry['path']}, found {len(matches)}")
        found[entry["path"]] = matches[0]
    return found


def check_versions(ver):
    stale = {path: value for path, value in declared_versions().items() if value != ver}
    if stale:
        listed = ", ".join(f"{path} says {value}" for path, value in stale.items())
        raise ValueError(f"VERSION is {ver} but {listed}. Run: make set-version V={ver}")


def set_version(new):
    if not re.fullmatch(r"[0-9]+\.[0-9]+\.[0-9]+", new or ""):
        raise ValueError("Give the new version as MAJOR.MINOR.PATCH")
    for entry in CONFIG.get("version_files", []):
        path = ROOT / entry["path"]
        text = path.read_text(encoding="utf-8")
        pattern = re.compile(entry["pattern"], re.M)
        if len(pattern.findall(text)) != 1:
            raise ValueError(f"Expected one version declaration in {entry['path']}")
        text = pattern.sub(lambda m: m.group(0)[:m.start(1) - m.start(0)] + new +
                           m.group(0)[m.end(1) - m.start(0):], text)
        path.write_text(text, encoding="utf-8")
    (ROOT / "VERSION").write_text(new + "\n", encoding="utf-8")
    changelog = (ROOT / "CHANGELOG.md").read_text(encoding="utf-8")
    if not re.search(rf"^## {re.escape(new)}\s*$", changelog, re.M):
        print(f"Add a '## {new}' section to CHANGELOG.md before building.")


def bump_build():
    number = build_number() + 1
    (ROOT / BUILD_FILE).write_text(f"{number}\n", encoding="utf-8")
    return number


# --- what goes into a release ------------------------------------------------

def gitignore_rules(directory, relative):
    rules = []
    path = directory / ".gitignore"
    if path.is_file():
        for line in path.read_text(encoding="utf-8").splitlines():
            line = line.strip()
            if not line or line.startswith("#"):
                continue
            negate = line.startswith("!")
            line = line[1:] if negate else line
            only_dirs = line.endswith("/")
            # A slash anywhere but the end ties the pattern to this directory.
            anchored = "/" in line.rstrip("/")
            line = line.strip("/")
            rules.append((relative, line, negate, only_dirs, anchored))
    return rules


def ignored(path, is_dir, rules):
    result = False
    for base, pattern, negate, only_dirs, anchored in rules:
        if only_dirs and not is_dir:
            continue
        try:
            local = path.relative_to(base).as_posix() if base != Path(".") else path.as_posix()
        except ValueError:
            continue
        candidates = [local] if anchored else [local, path.name]
        if any(fnmatch.fnmatchcase(c, pattern) for c in candidates):
            result = not negate
    return result


def walk(directory=ROOT, relative=Path("."), rules=()):
    rules = list(rules) + gitignore_rules(directory, relative)
    for entry in sorted(directory.iterdir()):
        path = (relative / entry.name) if relative != Path(".") else Path(entry.name)
        if entry.name in ALWAYS_SKIPPED or (relative == Path(".") and entry.name in ROOT_SKIPPED):
            continue
        if entry.is_symlink():
            raise ValueError(f"Symbolic link in release inputs: {path}")
        if ignored(path, entry.is_dir(), rules):
            continue
        if entry.is_dir():
            yield from walk(entry, path, rules)
        elif entry.is_file():
            yield path


def source_files():
    """git's tracked files in a checkout, .gitignore applied by hand otherwise."""
    if (ROOT / ".git").exists() and shutil.which("git"):
        names = [Path(n) for n in run("git", "ls-files", "-z", capture=True).split("\0") if n]
        files = sorted(n for n in names if (ROOT / n).is_file())
        for n in files:
            if (ROOT / n).is_symlink():
                raise ValueError(f"Symbolic link in release inputs: {n}")
    else:
        files = sorted(walk())
    bad = sorted(n.as_posix() for n in files if n.as_posix() in FORBIDDEN or n.name in FORBIDDEN)
    if bad:
        raise ValueError("Refusing to package local secrets or state: " + ", ".join(bad))
    return files


def digest_bytes(data):
    return hashlib.sha256(data).hexdigest()


def digest(path):
    sha = hashlib.sha256()
    with path.open("rb") as stream:
        for chunk in iter(lambda: stream.read(65536), b""):
            sha.update(chunk)
    return sha.hexdigest()


def inventory(paths):
    return {p.as_posix(): digest(ROOT / p) for p in paths}


def executable(path):
    return bool((ROOT / path).stat().st_mode & 0o111)


def package_names(ver):
    prefix = f"{NAME}-{ver}"
    names = [f"{prefix}.{kind}" for kind in CONFIG.get("archives", ["tar.gz"])]
    names += [a["name"].format(name=NAME, version=ver) for a in CONFIG.get("artifacts", [])]
    return names


def notes(ver):
    content = (ROOT / "CHANGELOG.md").read_text(encoding="utf-8")
    match = re.search(rf"^## {re.escape(ver)}\s*\n(.*?)(?=^## |\Z)", content, re.M | re.S)
    if not match or not match[1].strip():
        raise ValueError(f"CHANGELOG.md has no '## {ver}' section")
    return f"# {TITLE} {ver}\n\n{match[1].strip()}\n"


def write_tar(target, prefix, paths):
    with open(target, "wb") as raw:
        # mtime=0 in the gzip header too, or every build differs by a timestamp.
        with gzip.GzipFile(fileobj=raw, mode="wb", mtime=0) as gz:
            with tarfile.open(fileobj=gz, mode="w", format=tarfile.PAX_FORMAT) as archive:
                for path in paths:
                    data = (ROOT / path).read_bytes()
                    info = tarfile.TarInfo(f"{prefix}/{path.as_posix()}")
                    info.size, info.mtime = len(data), EPOCH
                    info.mode = 0o755 if executable(path) else 0o644
                    info.uid = info.gid = 0
                    info.uname = info.gname = ""
                    archive.addfile(info, io.BytesIO(data))


def write_zip(target, prefix, paths):
    with zipfile.ZipFile(target, "w", zipfile.ZIP_DEFLATED) as archive:
        for path in paths:
            info = zipfile.ZipInfo(f"{prefix}/{path.as_posix()}", date_time=(1980, 1, 1, 0, 0, 0))
            info.external_attr = (0o100755 if executable(path) else 0o100644) << 16
            info.compress_type = zipfile.ZIP_DEFLATED
            archive.writestr(info, (ROOT / path).read_bytes())


def archive_contents(path):
    if path.name.endswith(".tar.gz"):
        with tarfile.open(path, "r:gz") as archive:
            members = archive.getmembers()
            if not all(m.isfile() for m in members):
                raise ValueError(f"Unexpected non-file members in {path.name}")
            return {m.name: digest_bytes(archive.extractfile(m).read()) for m in members}
    with zipfile.ZipFile(path) as archive:
        return {n: digest_bytes(archive.read(n)) for n in archive.namelist()}


def verify_archives(directory, manifest):
    prefix = f"{NAME}-{manifest['version']}"
    expected = {f"{prefix}/{name}": sha for name, sha in manifest["source"].items()}
    for name in manifest["archives"]:
        if name.endswith((".tar.gz", ".zip")) and name.startswith(prefix + "."):
            if archive_contents(directory / name) != expected:
                raise ValueError(f"{name} does not hold exactly the packaged source")
    for artifact in CONFIG.get("artifacts", []):
        name = artifact["name"].format(name=NAME, version=manifest["version"])
        for required in artifact.get("must_contain", []):
            with zipfile.ZipFile(directory / name) as archive:
                if required not in archive.namelist():
                    raise ValueError(f"{name} is missing {required}")


# --- commands ----------------------------------------------------------------

def run_checks():
    for step in CONFIG.get("checks", []):
        # A step that needs something only some machines have - a test
        # database, say - names the variable that says it is there.
        if step.get("if_env") and not os.environ.get(step["if_env"]):
            print(f"==> skipped {' '.join(step['run'])}: {step['if_env']} is not set", flush=True)
            continue
        missing = [tool for tool in step.get("requires", []) if not shutil.which(tool)]
        if missing:
            raise ValueError(f"Check '{' '.join(step['run'])}' needs {', '.join(missing)}, which is not installed")
        print("==> " + " ".join(step["run"]), flush=True)
        run(*step["run"])


def build(output, ver):
    check_versions(ver)
    output.mkdir(parents=True, exist_ok=True)
    paths = source_files()
    source = inventory(paths)
    run_checks()
    if inventory(source_files()) != source:
        raise ValueError("The checks changed tracked files; commit or revert that first")
    archives = package_names(ver)
    prefix = f"{NAME}-{ver}"
    with tempfile.TemporaryDirectory(prefix=".build-", dir=output) as temp:
        work = Path(temp)
        for name in archives:
            if name == f"{prefix}.tar.gz":
                write_tar(work / name, prefix, paths)
            elif name == f"{prefix}.zip":
                write_zip(work / name, prefix, paths)
        for artifact in CONFIG.get("artifacts", []):
            built = ROOT / artifact["path"]
            if not built.is_file():
                raise ValueError(f"The checks did not produce {artifact['path']}")
            shutil.copy2(built, work / artifact["name"].format(name=NAME, version=ver))
        if inventory(source_files()) != source:
            raise ValueError("Source changed during the release build")
        manifest = {
            "name": NAME, "version": ver, "build": build_number(), "archives": archives, "source": source,
            "artifacts": {n: {"sha256": digest(work / n), "bytes": (work / n).stat().st_size} for n in archives},
        }
        verify_archives(work, manifest)
        for name, meta in manifest["artifacts"].items():
            (work / (name + ".sha256")).write_text(f"{meta['sha256']}  {name}\n", encoding="ascii")
        atomic_json(work / MANIFEST, manifest)
        for name in [*archives, *(n + ".sha256" for n in archives), MANIFEST]:
            (work / name).replace(output / name)


def check(output, ver):
    manifest = json.loads((output / MANIFEST).read_text(encoding="utf-8"))
    if manifest["version"] != ver or manifest["archives"] != package_names(ver):
        raise ValueError("The build manifest has the wrong version or archive layout")
    check_versions(ver)
    if manifest["source"] != inventory(source_files()):
        raise ValueError("Source changed since the release build")
    for name in manifest["archives"]:
        meta = manifest["artifacts"][name]
        if (output / name).stat().st_size != meta["bytes"] or digest(output / name) != meta["sha256"]:
            raise ValueError(f"Artifact changed: {name}")
        if (output / (name + ".sha256")).read_text(encoding="ascii") != f"{meta['sha256']}  {name}\n":
            raise ValueError(f"Checksum changed: {name}")
    verify_archives(output, manifest)
    return manifest


def prepare(output, ver):
    manifest = check(output, ver)
    release = output / "release"
    release.mkdir(exist_ok=True)
    with tempfile.TemporaryDirectory(prefix=".prepare-", dir=release) as temp:
        prepared = Path(temp) / "github-assets"
        prepared.mkdir()
        for name in manifest["archives"]:
            for asset in (name, name + ".sha256"):
                shutil.copy2(output / asset, prepared / asset)
                if digest(output / asset) != digest(prepared / asset):
                    raise ValueError(f"Copy failed verification: {asset}")
        (prepared / "release-notes.md").write_text(notes(ver), encoding="utf-8")
        target = release / "github-assets"
        previous = Path(temp) / "previous"
        if target.exists():
            target.rename(previous)
        try:
            prepared.rename(target)
        except OSError:
            if previous.exists():
                previous.rename(target)
            raise
    atomic_json(release / "manifest.json", {
        "version": ver, "artifacts": manifest["artifacts"], "build_manifest_sha256": digest(output / MANIFEST),
    })


def publish(output, ver):
    manifest = check(output, ver)
    release = output / "release"
    commit = run("git", "rev-parse", "HEAD", capture=True).strip()
    tracked = set(run("git", "ls-files", capture=True).splitlines())
    if tracked != set(manifest["source"]) or run("git", "status", "--porcelain", capture=True).strip():
        raise ValueError("Publication needs a clean commit holding exactly the packaged source")
    prepared = json.loads((release / "manifest.json").read_text(encoding="utf-8"))
    if prepared["build_manifest_sha256"] != digest(output / MANIFEST):
        raise ValueError("Preparation is out of date: run make release-prepare")
    directory = release / "github-assets"
    hashes = {}
    for name in manifest["archives"]:
        for asset in (name, name + ".sha256"):
            hashes[asset] = digest(output / asset)
            if digest(directory / asset) != hashes[asset]:
                raise ValueError(f"Prepared asset differs from the build: {asset}")
    if (directory / "release-notes.md").read_text(encoding="utf-8") != notes(ver):
        raise ValueError("Prepared release notes differ from the changelog")
    token = os.environ.get("GITHUB_TOKEN", "").strip()
    if not token:
        raise ValueError("Set GITHUB_TOKEN to a token with Contents: read and write on " + GITHUB)
    github = GitHub({"github": GITHUB, "tag": ver, "commit": commit, "version": ver, "title": TITLE,
                     "notes": notes(ver), "files": hashes}, directory, token=token)
    github.preflight()
    remote = run("git", "ls-remote", GITHUB_GIT, f"refs/heads/{BRANCH}", f"refs/tags/{ver}",
                 f"refs/tags/{ver}^{{}}", capture=True)
    refs = {ref: sha for sha, ref in (line.split() for line in remote.splitlines())}
    tagref = f"refs/tags/{ver}"
    if refs.get(f"refs/heads/{BRANCH}") != commit:
        raise ValueError(f"Push this commit to {BRANCH} on GitHub before publishing")
    if refs.get(tagref + "^{}", refs.get(tagref)) not in (None, commit):
        raise ValueError("The release tag already points at a different commit on GitHub")
    if tagref not in refs:
        if subprocess.run(["git", "show-ref", "--verify", "--quiet", tagref], cwd=ROOT).returncode != 0:
            run("git", "tag", "-a", ver, "-m", f"{TITLE} {ver}", commit)
        if run("git", "rev-parse", tagref + "^{commit}", capture=True).strip() != commit:
            raise ValueError("The local release tag points at a different commit")
        run("git", "push", GITHUB_GIT, tagref)
    github.publish()
    atomic_json(release / "github-receipt.json", {
        "url": f"{GITHUB}/releases/tag/{ver}", "commit": commit, "build": manifest["build"], "files": hashes,
    })
    print(f"{TITLE} {ver} published: {GITHUB}/releases/tag/{ver}")


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("command", choices=("plan", "build", "check", "prepare", "publish",
                                            "set-version", "bump-build", "version"))
    parser.add_argument("value", nargs="?", help="the new version, for set-version")
    parser.add_argument("--output", type=Path, default=ROOT / "dist")
    parser.add_argument("--to", choices=("github",))
    parser.add_argument("--confirm-publish", action="store_true")
    args = parser.parse_args()
    output = args.output.resolve()

    if args.command == "set-version":
        set_version(args.value)
        print(f"{TITLE} is now {args.value}")
        return
    if args.command == "bump-build":
        print(f"{TITLE} build {bump_build()}")
        return
    ver = version()
    if args.command == "version":
        print(ver)
        return
    notes(ver)
    if args.command == "plan":
        check_versions(ver)
        print(f"{TITLE} {ver} (build {build_number()})\nOutput: {output}")
        print(f"Source: {len(source_files())} files")
        for step in CONFIG.get("checks", []):
            when = f" (when {step['if_env']} is set)" if step.get("if_env") else ""
            print("  check: " + " ".join(step["run"]) + when)
        for name in package_names(ver):
            print(f"  {name} + SHA-256")
        print(f"Publish: {GITHUB}/releases/tag/{ver}")
        return
    if args.command == "publish":
        if not args.to or not args.confirm_publish:
            parser.error("publish needs --to github and --confirm-publish")
        publish(output, ver)
        return
    {"build": build, "check": check, "prepare": prepare}[args.command](output, ver)
    print(f"{TITLE} {ver} {args.command}: {output}")


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError, KeyError, ReleaseError, subprocess.CalledProcessError, zipfile.BadZipFile,
            tarfile.TarError) as exc:
        raise SystemExit(f"Release error: {exc}")
