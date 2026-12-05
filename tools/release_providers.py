"""GitHub release provider, adapted from AmiNotis/AmiHASS. See RELEASE-LICENSE.txt."""
import json
import os
from pathlib import Path
import re
import tempfile
import urllib.error
import urllib.parse
import urllib.request


class ReleaseError(ValueError):
    pass


def canonical(value):
    return json.dumps(value, sort_keys=True).encode("utf-8")


def atomic_json(path, value):
    with tempfile.NamedTemporaryFile(dir=path.parent, delete=False) as stream:
        temp = Path(stream.name)
    try:
        temp.write_bytes(canonical(value) + b"\n")
        temp.replace(path)
    finally:
        temp.unlink(missing_ok=True)


def need(condition, message):
    if not condition:
        raise ReleaseError(message)


def load(path):
    need(path.is_file() and not path.is_symlink(), 'Missing or linked metadata: ' + path.name)
    return json.loads(path.read_text())


def repo_url(url, github=False):
    p = urllib.parse.urlsplit(url)
    need(p.scheme == 'https' and p.hostname and p.netloc == p.hostname and
         not p.username and not p.password and not p.query and not p.fragment,
         'Repository must be a credential-free HTTPS URL without a port/query')
    need(re.fullmatch(r'[A-Za-z0-9][A-Za-z0-9.-]*', p.hostname) and
         (not github or p.hostname == 'github.com'), 'Unexpected repository host')
    parts = p.path.strip('/').split('/')
    need(len(parts) >= 2 and (not github or len(parts) == 2) and
         all(re.fullmatch(r'[A-Za-z0-9_][A-Za-z0-9_.-]*', x) and x not in ('.', '..') for x in parts),
         'Invalid repository path')
    need(not parts[-1].endswith('.git') and p.path == '/' + '/'.join(parts), 'Use the canonical repository web URL')
    return p.hostname, '/'.join(parts)


class SameOriginReadRedirect(urllib.request.HTTPRedirectHandler):
    """GitLab's latest permalink redirects to its canonical project URL."""
    max_redirections = 5
    max_repeats = 2
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        source = urllib.parse.urlsplit(req.full_url)
        target = urllib.parse.urlsplit(newurl)
        if req.get_method() != 'GET' or target.scheme != 'https' or target.netloc != source.netloc or target.username or target.password:
            return None
        return super().redirect_request(req, fp, code, msg, headers, newurl)

class API:
    """HTTPS only; API calls never forward authorization through redirects."""
    def __init__(self, origin, token, github=False):
        self.origin = origin
        self.installation_token = github and token.startswith('ghs_')
        self.headers = {'User-Agent': 'RetroHive-release', 'Accept': 'application/json'}
        if github:
            self.headers.update({'Authorization': 'Bearer ' + token, 'Accept': 'application/vnd.github+json',
                                 'X-GitHub-Api-Version': '2022-11-28'})
        else:
            self.headers['PRIVATE-TOKEN'] = token
        self.opener = urllib.request.build_opener(SameOriginReadRedirect())

    def open(self, url, method='GET', data=None, headers=None, missing=False):
        p = urllib.parse.urlsplit(url)
        need(p.scheme == 'https' and not p.username and not p.password, 'Invalid API destination')
        h = dict(self.headers)
        allowed = {self.origin}
        if self.origin == 'https://api.github.com':
            allowed.add('https://uploads.github.com')
        need(p.scheme + '://' + p.netloc in allowed, 'API origin mismatch')
        h.update(headers or {})
        try:
            return self.opener.open(urllib.request.Request(url, data=data, headers=h, method=method), timeout=60)
        except urllib.error.HTTPError as exc:
            if missing and exc.code == 404:
                return None
            raise ReleaseError('Release service returned HTTP ' + str(exc.code)) from None
        except (urllib.error.URLError, OSError):
            raise ReleaseError('Release service connection failed') from None

    def json(self, url, method='GET', data=None, file=None, missing=False):
        headers = {}
        if file:
            with file.open('rb') as stream:
                response = self.open(url, method, stream, {'Content-Type': 'application/octet-stream',
                                                         'Content-Length': str(file.stat().st_size)}, missing)
        else:
            body = canonical(data) if data is not None else None
            if body is not None:
                headers['Content-Type'] = 'application/json'
            response = self.open(url, method, body, headers, missing)
        if response is None:
            return None
        with response:
            raw = response.read(8 * 1024 * 1024 + 1)
        need(len(raw) <= 8 * 1024 * 1024, 'Oversized API response')
        return json.loads(raw)

    def pages(self, url):
        result = []
        for page in range(1, 1001):
            items = self.json(url + ('&' if '?' in url else '?') + 'per_page=100&page=' + str(page))
            need(isinstance(items, list), 'Invalid paginated response')
            result.extend(items)
            if len(items) < 100:
                return result
        raise ReleaseError('Release service pagination limit exceeded')

class GitHub:
    def __init__(self, manifest, directory, api=None, token=None):
        self.m, self.directory = manifest, directory
        host, path = repo_url(manifest['github'], True)
        self.base = 'https://api.github.com/repos/' + path
        self.upload = 'https://uploads.github.com/repos/' + path
        self.api = api or API('https://api.github.com', token or os.environ['GITHUB_TOKEN'], True)

    def release(self):
        releases = self.api.pages(self.base + '/releases')
        found = [x for x in releases if x['tag_name'] == self.m['tag']]
        need(len(found) <= 1, 'Duplicate GitHub releases')
        return found[0] if found else None

    def assets(self, release):
        ident = str(release['id'])
        need(ident.isdigit(), 'Invalid GitHub release ID')
        return self.api.pages(self.base + '/releases/' + ident + '/assets')

    def verify(self, release, complete=False):
        need((release.get('body') or '') == self.m['notes'], 'GitHub release notes conflict')
        assets = self.assets(release)
        names = [a['name'] for a in assets]
        need(len(names) == len(set(names)) and set(names) <= set(self.m['files']), 'Unexpected GitHub release assets')
        for asset in assets:
            name = asset['name']
            need(asset.get('state') == 'uploaded' and asset.get('digest') == 'sha256:' + self.m['files'][name] and
                 asset.get('size') == (self.directory / name).stat().st_size, 'Unknown or conflicting GitHub asset: ' + name)
        if complete or not release['draft']:
            need(set(names) == set(self.m['files']), 'Published GitHub release has an incomplete asset inventory')
        return set(names)

    def preflight(self):
        repo = self.api.json(self.base)
        need(repo.get('html_url', '').lower() == self.m['github'].lower(), 'GitHub repository identity mismatch; check the configured repository URL')
        need(not repo.get('archived') and not repo.get('disabled'), 'GitHub repository is archived or disabled')
        if getattr(self.api,'installation_token',False):
            # Installation tokens act as an App, not as a repository user.
            # The user-role permissions.push value is not their Contents grant.
            found=False
            for page in range(1,1001):
                listing=self.api.json('https://api.github.com/installation/repositories?per_page=100&page='+str(page))
                entries=listing.get('repositories') if isinstance(listing,dict) else None
                need(isinstance(entries,list),'Invalid GitHub installation repository response')
                for entry in entries:
                    if entry.get('id')==repo.get('id') and repo.get('id') is not None and entry.get('html_url', '').lower()==self.m['github'].lower():
                        found=True
                if found or len(entries)<100:
                    break
            need(found,'GitHub App token does not include the configured repository')
            # This read-only check proves installation access. GitHub enforces
            # Contents:write on release creation/upload; it is not a user role.
        else:
            permissions=repo.get('permissions')
            need(isinstance(permissions,dict) and 'push' in permissions,
                 'GitHub did not report repository write access for this credential; check the configured token and repository access')
            need(permissions['push'] is True,
                 'GitHub reports push=false for the configured user credential. Check its account/resource owner, selected repository, Contents read/write permission and organization approval in the configured credential store')
        release = self.release()
        if release:
            self.verify(release)

    def publish(self):
        release = self.release()
        if release is None:
            release = self.api.json(self.base + '/releases', 'POST',
                                    {'tag_name': self.m['tag'], 'target_commitish': self.m['commit'],
                                     'name': self.m['title'] + ' ' + self.m['version'], 'body': self.m['notes'],
                                     'draft': True, 'prerelease': False})
        existing = self.verify(release)
        ident = str(release['id'])
        for name, digest in self.m['files'].items():
            if name not in existing:
                asset = self.api.json(self.upload + '/releases/' + ident + '/assets?name=' + urllib.parse.quote(name),
                                      'POST', file=self.directory / name)
                need(asset.get('digest') == 'sha256:' + digest and asset.get('state') == 'uploaded' and
                     asset.get('size') == (self.directory / name).stat().st_size,
                     'GitHub did not verify uploaded asset: ' + name)
        self.verify(release, True)
        self.api.json(self.base + '/releases/' + ident, 'PATCH',
                      {'name': self.m['title'] + ' ' + self.m['version'], 'draft': False, 'prerelease': False, 'make_latest': 'true'})
        final = self.release()
        need(final and not final['draft'] and final.get('prerelease') is False,
             'GitHub release is not a normal published release')
        self.verify(final, True)
        latest = self.api.json(self.base + '/releases/latest')
        need(latest and latest.get('tag_name') == self.m['tag'], 'GitHub release is not latest')
