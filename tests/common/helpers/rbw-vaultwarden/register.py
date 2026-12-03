"""Creates a throwaway Bitwarden account the way the official clients do.

Usage: register.py SCRIPTING_CHECK SERVER EMAIL PASSWORD

SCRIPTING_CHECK is rbw-ng's tools/scripting-check at the pinned tag. Its
register() is used as it is: the file only defines functions and constants
at import and runs its checks under `if __name__ == "__main__"`, so loading
it under another name runs nothing.
"""

import importlib.machinery
import importlib.util
import sys


def load(path):
    loader = importlib.machinery.SourceFileLoader("scripting_check", path)
    spec = importlib.util.spec_from_loader("scripting_check", loader)
    module = importlib.util.module_from_spec(spec)
    loader.exec_module(module)
    return module


def main():
    if len(sys.argv) != 5:
        sys.exit(__doc__)
    scripting_check, server, email, password = sys.argv[1:]
    load(scripting_check).register(server, email, password)


if __name__ == "__main__":
    main()
