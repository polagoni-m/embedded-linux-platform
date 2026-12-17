#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Structural clock-domain-crossing check on a Yosys JSON netlist.

A small, rule-based stand-in for a commercial CDC tool. It works on the
flattened RTL netlist that `yosys ... ; proc; flatten; memory -nomap;
write_json` produces (see scripts/run_cdc.sh) and finds every flop whose
data/enable inputs depend, through combinational logic, on a flop or memory
clocked by a different clock. Each crossing is then classified:

  OK        first stage of a 2-flop synchroniser: fed straight from a flop of
            the source domain, and its output feeds exactly one flop of the
            destination domain (the second stage). Recognised from the
            structure; the cdc_sync attribute in rtl/cdc/sync_2ff.sv only names it.
  OK-GRAY   a multi-bit register crossing through per-bit synchronisers whose
            source register carries the cdc_gray attribute (Gray-coded).
  WAIVED    read data of a memory marked cdc_fifo_mem (async FIFO storage: the
            Gray pointer handshake guarantees the word is stable before it is read).
  ERROR     CDC-NOSYNC  crossing into a flop that is not a synchroniser
            CDC-COMBO   combinational logic between the source flop and the synchroniser
            CDC-1FF     synchroniser first stage without a single second stage
            CDC-BUS     multi-bit register synchronised bit by bit without Gray coding
  WARN      CDC-RECONV  two or more separately synchronised signals from the same
            source domain reconverge in logic (their relative timing is lost)

Primary inputs get a domain from --port-domain PORT=DOMAIN (DOMAIN may be a
clock port name or any label, e.g. 'async'); unlisted inputs are assumed to
be synchronous to whatever consumes them. Asynchronous reset pins are not
traced (reset synchronisers are a separate check, see the README).

Exit status: 0 if there is no ERROR, 1 otherwise.
"""
import argparse
import json
import re
import sys
from collections import defaultdict

FF_TYPES = {"$dff", "$adff", "$dffe", "$adffe", "$sdff", "$sdffe", "$sdffce",
            "$dffsr", "$dffsre", "$aldff", "$aldffe"}
FF_DATA_PORTS = ("D", "EN", "SRST", "SET", "CLR", "AD", "ALOAD")
MEM_TYPES = {"$mem", "$mem_v2"}


def attr_true(attrs, name):
    v = attrs.get(name)
    if v is None:
        return False
    try:
        return int(str(v), 2) != 0
    except ValueError:
        return True


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("json")
    ap.add_argument("--top", required=True)
    ap.add_argument("--port-domain", action="append", default=[], metavar="PORT=DOMAIN")
    ap.add_argument("--title", default="")
    ap.add_argument("--md", help="write a markdown report here")
    args = ap.parse_args()

    design = json.load(open(args.json))
    mod = design["modules"][args.top]
    ports = mod["ports"]
    cells = mod["cells"]
    netnames = mod["netnames"]
    port_domain = dict(pd.split("=", 1) for pd in args.port_domain)

    # bit -> human name(s); prefer public names
    bit_names = defaultdict(list)
    bit_attrs = defaultdict(dict)
    for name, nn in netnames.items():
        hidden = nn.get("hide_name", 0) or name.startswith("$")
        for i, b in enumerate(nn["bits"]):
            if isinstance(b, str):
                continue
            label = name if len(nn["bits"]) == 1 else f"{name}[{i}]"
            bit_names[b].append((hidden, len(name), label, name))
            for k, v in nn.get("attributes", {}).items():
                bit_attrs[b][k] = v

    def bname(b):
        c = sorted(bit_names.get(b, [(1, 0, f"<bit {b}>", f"<bit {b}>")]))
        return c[0][2]

    def breg(b):
        c = sorted(bit_names.get(b, [(1, 0, f"<bit {b}>", f"<bit {b}>")]))
        return c[0][3]

    # input port bits
    in_port_bit = {}
    for pname, p in ports.items():
        if p["direction"] == "input":
            for b in p["bits"]:
                if not isinstance(b, str):
                    in_port_bit[b] = pname

    # drivers and loads
    driver = {}          # bit -> (cell name, port)
    loads = defaultdict(list)
    for cname, c in cells.items():
        dirs = c.get("port_directions", {})
        for pn, bits in c["connections"].items():
            for b in bits:
                if isinstance(b, str):
                    continue
                if dirs.get(pn) == "output":
                    driver[b] = (cname, pn)
                else:
                    loads[b].append((cname, pn))

    def clock_domain(bits):
        b = bits[0]
        seen = 0
        while b not in in_port_bit and b in driver and seen < 20:
            cn, _ = driver[b]
            c = cells[cn]
            ins = [x for pn, xs in c["connections"].items()
                   if c["port_directions"].get(pn) == "input" for x in xs if not isinstance(x, str)]
            if len(ins) != 1:
                break
            b = ins[0]
            seen += 1
        return in_port_bit.get(b, f"<internal clock {bname(b)}>")

    # state elements
    ff_dom = {}
    for cname, c in cells.items():
        if c["type"] in FF_TYPES:
            ff_dom[cname] = clock_domain(c["connections"]["CLK"])
    mem_info = {}
    for cname, c in cells.items():
        if c["type"] in MEM_TYPES:
            wclk = [b for b in c["connections"].get("WR_CLK", []) if not isinstance(b, str)]
            # a memory without a write port is a ROM: constant, no domain
            dom = clock_domain(wclk) if wclk else None
            mem_info[cname] = (dom, attr_true(c.get("attributes", {}), "cdc_fifo_mem"),
                               c.get("parameters", {}).get("MEMID", cname))

    # backward cone of one bit: returns {(kind, elem, bit): has_logic}
    memo = {}

    def cone(b, depth=0):
        if b in memo:
            return memo[b]
        res = {}
        memo[b] = res
        if isinstance(b, str):
            return res
        if b in in_port_bit:
            res[("port", in_port_bit[b], b)] = False
            return res
        if b not in driver:
            return res
        cn, pn = driver[b]
        c = cells[cn]
        if c["type"] in FF_TYPES:
            res[("ff", cn, b)] = False
            return res
        if c["type"] in MEM_TYPES:
            res[("mem", cn, b)] = False
            # the read address is still logic in the reader's domain
            for x in c["connections"].get("RD_ADDR", []):
                for k, _ in cone(x, depth + 1).items():
                    res[k] = True
            return res
        for ipn, xs in c["connections"].items():
            if c["port_directions"].get(ipn) != "input":
                continue
            for x in xs:
                for k, _ in cone(x, depth + 1).items():
                    res[k] = True   # passed through at least one gate
        return res

    def src_domain(key):
        kind, elem, _ = key
        if kind == "ff":
            return ff_dom[elem]
        if kind == "mem":
            return mem_info[elem][0]
        return port_domain.get(elem)

    # find crossings, per destination flop bit
    findings = []      # (severity, rule, src, src_dom, dst, dst_dom, note)
    sync_first = {}    # dest bit -> (src key, dst domain)
    for cname, c in cells.items():
        if c["type"] not in FF_TYPES:
            continue
        ddom = ff_dom[cname]
        qbits = c["connections"]["Q"]
        for pn in FF_DATA_PORTS:
            if pn not in c["connections"]:
                continue
            for i, b in enumerate(c["connections"][pn]):
                srcs = cone(b)
                qb = qbits[i] if pn == "D" else qbits[0]
                for key, has_logic in srcs.items():
                    sdom = src_domain(key)
                    if sdom is None or sdom == ddom:
                        continue
                    kind, elem, sb = key
                    sname = bname(sb) if kind != "mem" else mem_info[elem][2].strip("\\")
                    dname = bname(qb)
                    if kind == "mem" and mem_info[elem][1]:
                        findings.append(("WAIVED", "FIFO-MEM", sname, sdom, dname, ddom,
                                         "async FIFO storage read; protected by Gray pointer handshake"))
                        continue
                    # synchroniser first stage?
                    q_loads = loads.get(qb, [])
                    ff_loads = [(ln, lp) for ln, lp in q_loads if cells[ln]["type"] in FF_TYPES]
                    direct = (pn == "D" and not has_logic and len(srcs) == 1)
                    second_ok = (len(q_loads) == 1 and len(ff_loads) == 1 and ff_loads[0][1] == "D"
                                 and ff_dom[ff_loads[0][0]] == ddom)
                    named_sync = attr_true(bit_attrs.get(qb, {}), "cdc_sync")
                    if direct and second_ok:
                        sync_first[qb] = (key, ddom)
                        findings.append(("OK", "SYNC2", sname, sdom, dname, ddom,
                                         "2-flop synchroniser" + (" (cdc_sync)" if named_sync else " (inferred)")))
                    elif named_sync or (second_ok and pn == "D"):
                        rule = "CDC-COMBO" if has_logic or len(srcs) > 1 else "CDC-1FF"
                        note = ("combinational logic in front of the synchroniser" if rule == "CDC-COMBO"
                                else "first stage does not feed exactly one second-stage flop")
                        findings.append(("ERROR", rule, sname, sdom, dname, ddom, note))
                    else:
                        findings.append(("ERROR", "CDC-NOSYNC", sname, sdom, dname, ddom,
                                         "crossing into a flop that is not a synchroniser"
                                         + (" (through logic)" if has_logic else "")))

    # bus rule: several bits of one source register synchronised bit-wise
    bus = defaultdict(set)
    for qb, (key, ddom) in sync_first.items():
        kind, elem, sb = key
        if kind == "ff":
            bus[(breg(sb), ddom)].add(sb)
    for (sreg, ddom), sbits in bus.items():
        if len(sbits) < 2:
            continue
        gray = any(attr_true(bit_attrs.get(sb, {}), "cdc_gray") for sb in sbits)
        if gray:
            findings.append(("OK", "GRAY-BUS", sreg, "", f"{len(sbits)}-bit bus", ddom,
                             "Gray-coded register (cdc_gray), one bit changes per source clock"))
        else:
            findings.append(("ERROR", "CDC-BUS", sreg, "", f"{len(sbits)}-bit bus", ddom,
                             "multi-bit register synchronised bit by bit without Gray coding"))

    # reconvergence: a non-synchroniser flop fed by >1 distinct synchronised signals from one domain
    sync_second = {}
    for qb, (key, ddom) in sync_first.items():
        (ln, _), = [(ln, lp) for ln, lp in loads[qb]]
        for q2 in cells[ln]["connections"]["Q"]:
            sync_second[q2] = (breg(key[2]), src_domain(key))
    sync_regs_q2 = {}
    for cname, c in cells.items():
        if c["type"] in FF_TYPES:
            for q in c["connections"]["Q"]:
                if q in sync_second:
                    sync_regs_q2[q] = sync_second[q]
    reconv = set()
    for cname, c in cells.items():
        if c["type"] not in FF_TYPES:
            continue
        groups = defaultdict(set)
        for pn in FF_DATA_PORTS:
            for b in c["connections"].get(pn, []):
                for key in cone(b):
                    if key[0] == "ff" and key[2] in sync_regs_q2:
                        sreg, sdom = sync_regs_q2[key[2]]
                        groups[sdom].add(sreg)
        for sdom, regs in groups.items():
            if len(regs) > 1:
                reconv.add((tuple(sorted(regs)), sdom, ff_dom[cname]))
    for regs, sdom, ddom in sorted(reconv):
        findings.append(("WARN", "CDC-RECONV", ", ".join(regs), sdom, "logic in " + ddom, ddom,
                         "separately synchronised signals reconverge; safe only if the protocol "
                         "keeps them stable relative to each other"))

    # de-duplicate per (severity, rule, source register, destination register)
    def reg_of(label):
        return re.sub(r"\[\d+\]$", "", label)
    agg = {}
    for sev, rule, s, sd, d, dd, note in findings:
        k = (sev, rule, reg_of(s), sd, reg_of(d), dd, note)
        agg[k] = agg.get(k, 0) + 1
    order = {"ERROR": 0, "WARN": 1, "WAIVED": 2, "OK": 3}
    rows = sorted(agg.items(), key=lambda kv: (order[kv[0][0]], kv[0][1], kv[0][2], kv[0][4]))
    n = defaultdict(int)
    for (sev, *_), cnt in rows:
        n[sev] += 1

    lines = []
    lines.append(f"### {args.title or args.top}")
    lines.append("")
    doms = sorted(set(ff_dom.values()))
    lines.append(f"Clock domains: {', '.join(doms)}; flops: {len(ff_dom)}; memories: {len(mem_info)}")
    lines.append("")
    lines.append("| Severity | Rule | Source | Src domain | Destination | Dst domain | Bits | Note |")
    lines.append("|---|---|---|---|---|---|---|---|")
    for (sev, rule, s, sd, d, dd, note), cnt in rows:
        lines.append(f"| {sev} | {rule} | `{s}` | {sd} | `{d}` | {dd} | {cnt} | {note} |")
    lines.append("")
    lines.append(f"Summary: {n['ERROR']} ERROR, {n['WARN']} WARN, {n['WAIVED']} WAIVED, {n['OK']} OK")
    text = "\n".join(lines)
    print(text)
    if args.md:
        with open(args.md, "a") as f:
            f.write(text + "\n\n")
    return 1 if n["ERROR"] else 0


if __name__ == "__main__":
    sys.exit(main())
