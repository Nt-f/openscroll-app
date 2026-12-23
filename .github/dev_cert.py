"""Keeps the iOS archive from leaving a development certificate behind.

Xcode signs the archive with one it creates through the API key, as the
fresh Mac has none, and the account can only hold so many. `before` notes the
certificates there are; `after` revokes any development certificate made
through the API since then: this run's own, and no other. Revoking one does
not affect apps on the App Store or TestFlight.

Reads ASC_KEY_PATH, ASC_KEY_ID and ASC_ISSUER_ID from the environment.
"""
import json
import os
import sys
import time
import urllib.request

import jwt

API = 'https://api.appstoreconnect.apple.com/v1/certificates'
NOTE = os.path.join(os.environ['RUNNER_TEMP'], 'certificates.json')


def call(method, url):
    now = int(time.time())
    token = jwt.encode({'iss': os.environ['ASC_ISSUER_ID'], 'iat': now, 'exp': now + 600, 'aud': 'appstoreconnect-v1'},
                       open(os.environ['ASC_KEY_PATH']).read(), algorithm='ES256', headers={'kid': os.environ['ASC_KEY_ID'], 'typ': 'JWT'})
    with urllib.request.urlopen(urllib.request.Request(url, method=method, headers={'Authorization': f'Bearer {token}'})) as r:
        body = r.read()
        return json.loads(body) if body else None


def main(when):
    certificates = call('GET', f'{API}?limit=200')['data']
    if when == 'before':
        with open(NOTE, 'w') as f:
            json.dump([c['id'] for c in certificates], f)
        print(f'{len(certificates)} certificates')
        return
    with open(NOTE) as f:
        there = set(json.load(f))
    for c in certificates:
        a = c['attributes']
        if c['id'] not in there and a.get('certificateType') in ('DEVELOPMENT', 'IOS_DEVELOPMENT') and 'Created via API' in (a.get('name') or ''):
            call('DELETE', f"{API}/{c['id']}")
            print('revoked this run\'s', a.get('certificateType'))


if __name__ == '__main__':
    try:
        main(sys.argv[1])
    except Exception as e:  # Never what fails a release.
        print(f'Certificates not looked after: {e}', file=sys.stderr)
