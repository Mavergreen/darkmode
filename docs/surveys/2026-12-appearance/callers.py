# platform: host-agnostic
"""callers.py LISTING SELECTOR: the call sites of SELECTOR in a disassembly listing of AppKit
(made as the survey says), and the functions holding them (each named by its start address;
look them up in appkit-methods' list). A function is taken to start at its `pushq %rbp`."""
import bisect, sys

listing, sel = sys.argv[1], sys.argv[2]
lines = open(listing).read().split('\n')
starts, hits = [], []
for i, l in enumerate(lines):
    if '\tpushq\t%rbp' in l:
        starts.append(i)
    if l.endswith('selector ref: ' + sel) or l.endswith('message ref: ' + sel):
        hits.append(i)
fns = sorted(set(lines[starts[bisect.bisect_right(starts, h) - 1]].split('\t')[0] for h in hits))
print(len(hits), 'sites in', len(fns), 'functions')
print('\n'.join(fns))
