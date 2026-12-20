"""Retired: vc-vanatrust now uses server-side Trust gear picking (!trustgear auto on|off)
and no longer carries a copy of vc-vanagear's scoring engine or data tables.
"""

import sys


def main():
    if "--check" in sys.argv:
        return
    print("vc-vanatrust uses server gear picking (!trustgear auto); nothing to sync.")


if __name__ == "__main__":
    main()
