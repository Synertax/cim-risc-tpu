#!/usr/bin/env python3
"""Write the KLayout rule deck for one part of the wire rules. usage: 04e_drc_rules.py li|ct|m1|wires > <deck>

The PDK's deck checks all wire layers in one run. That needs more than 7 GB of memory and takes most of the time. The deck
has one section per layer, so this script writes a copy in which only the sections of one part are left. No rule is changed.
The lines of the other sections become empty, so the line numbers in the log are those of the PDK's deck.
04e_parse_drc.py makes sure that the parts together have checked every rule.
"""
import re
import sys

DECK = "/foss/pdks/sky130A/libs.tech/klayout/drc/sky130A_mr.drc"
PARTS = {
    "li": ["li", "li_res"],
    "ct": ["mcon"],
    "m1": ["m1"],
    "wires": ["via", "m2", "via2", "m3", "via3", "m4", "via4", "m5", "pad", "moduleCut"],
}
# The rules of m1 use this layer from the section of mcon
SHARED = {"m1": "    mconnotace = mcon.not(areaid_ce)\n"}


def write_part(part, out):
    inside, section, seen, shared = False, None, [], 0
    with open(DECK, encoding="utf-8") as deck:
        for line in deck:
            if line in ("if BEOL\n", "end #BEOL\n"):
                inside = line.startswith("if")
            start = re.match(r'\s+log\("START: \S+ \((\w+)\)"\)', line)
            if inside and start:
                section = start.group(1)
                seen.append(section)
            use_shared = section and line == SHARED.get(part)
            shared += bool(use_shared)
            out.write(line if section is None or section in PARTS[part] or use_shared else "\n")
            if re.match(r'\s+log\("END: ', line):
                section = None
    assert sorted(seen) == sorted(sum(PARTS.values(), [])), f"the deck has other sections: {seen}"
    assert section is None and shared == (part in SHARED), f"the deck has changed: {section}, {shared}"


if __name__ == "__main__":
    sys.stdout.reconfigure(encoding="utf-8", newline="\n")
    write_part(sys.argv[1], sys.stdout)
