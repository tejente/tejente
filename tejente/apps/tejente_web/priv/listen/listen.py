#!/usr/bin/env python3
"""Waits for a handoff in a Tejente network and ends, so that the agent that ran it wakes up.

Usage: listen.py <url> <token> [seconds]

It only asks the address of `listen start` whether something arrived, with a temporary token that
can do nothing else. It prints one of its own three lines and never any text from the server.
"""

import http.client
import json
import sys
import time
import urllib.error
import urllib.request


class NoRedirect(urllib.request.HTTPRedirectHandler):
    """The token goes to the address given and nowhere else."""

    def redirect_request(self, *args, **kwargs):
        return None


def main(url, token, seconds=3600):
    opener = urllib.request.build_opener(NoRedirect)
    deadline = time.monotonic() + min(float(seconds), 3600)

    while time.monotonic() < deadline:
        request = urllib.request.Request(url, headers={"Authorization": f"Bearer {token}"})
        try:
            with opener.open(request, timeout=70) as response:
                if json.load(response).get("received") is True:
                    print("HANDOFF RECEIVED")
                    return 0
            time.sleep(min(1, max(deadline - time.monotonic(), 0)))
        except urllib.error.HTTPError as error:
            if error.code in (401, 410):
                print(f"LISTEN ENDED: {error.code}")
                return 1
            time.sleep(5)
        except (OSError, ValueError, http.client.HTTPException):
            time.sleep(5)

    print("NOTHING RECEIVED")
    return 0


if __name__ == "__main__":
    if len(sys.argv) not in (3, 4):
        sys.exit("usage: listen.py <url> <token> [seconds]")
    sys.exit(main(*sys.argv[1:]))
