"""What may be done at Cloudflare from the app. Each is asked for by hand, one at a time."""

import json
from collections.abc import Callable

from touchstone import cloudflare, cloudflare_worker
from touchstone.config import ConfigError


def put_back(account: str, name: str, version: str, instead_of: str) -> None:
    """Give out an earlier version of a Worker again. `instead_of` is what the owner saw running."""
    deploys = _told(lambda: cloudflare_worker.deployed(account, name))
    if not deploys or deploys[0].version != instead_of or deploys[0].is_split:
        raise ConfigError("it has changed since; look at it again")
    if version == instead_of or version not in {each.version for each in deploys}:
        raise ConfigError("this version did not run lately, so it cannot be put back from here")
    wish = json.dumps([{"version_id": version, "percentage": 100}])
    words = ("workers", "deployments", "create", "--worker", name)
    # Cloudflare itself refuses one that no longer fits, such as after a secret was changed.
    _told(
        lambda: cloudflare.said(
            *words, "--strategy", "percentage", "--versions", wish, account=account
        )
    )


def purge(zone: str) -> None:
    """Have everything fetched anew that is kept of a site."""
    wish = json.dumps({"purge_everything": True})
    _told(lambda: cloudflare.said("cache", "purge", "--force", "--body", wish, zone=zone))


def _told[T](ask: Callable[[], T]) -> T:
    try:
        return ask()
    except cloudflare.Refused:
        raise ConfigError(
            "the login of `cf` may not do this. Sign in again with `cf auth login` and allow it"
        ) from None
    except RuntimeError as error:
        raise ConfigError(str(error)) from None
