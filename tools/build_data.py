"""Builds lexicon.bin (word trie + next-word table) and emoji.json.
usage: build_data.py WORDFREQ_MSGPACK_GZ BIGRAMS_TXT VALID_JSON EMOJI_GROUPS EMOJI_KEYWORDS OUTDIR
VALID_JSON maps word -> "lower" | "Cap" | absent, produced by tools/check_words.js.
Format (little endian):
 header: 'FTH1', u32 nodeCount, u32 pairCount
 node 12 bytes: u8 char, u8 flags, u8 freq, u8 bestFreqBelow, u32 firstChild, u32 parent
   flags: 1 word, 2 may be suggested, 4 capitalised, 8 last sibling
 pair 20 bytes: u32 node, 4 x u32 follower node (0 = none), sorted by node
"""
import sys, gzip, json, struct, collections, re, msgpack
wf, big, valid, groups, kw, out = sys.argv[1:]
BAD = set("""fuck fucked fucker fuckers fucking fucks motherfucker motherfucking shit shits shitty bullshit bitch bitches cunt cunts
nigger niggers nigga niggas faggot faggots fag fags retard retarded retards whore whores slut sluts cock cocks dick dicks pussy
asshole assholes porn porno rape raped rapist cum dildo tranny kike spic chink wetback coon jizz tits blowjob""".split())
CONTR = """i'm i'll i've i'd don't can't won't didn't doesn't isn't aren't wasn't weren't haven't hasn't hadn't wouldn't couldn't shouldn't
it's that's what's there's here's who's he's she's let's where's how's you're they're we're you've they've we've you'll they'll we'll he'll she'll
it'll that'll you'd they'd we'd he'd she'd ain't y'all mustn't needn't o'clock""".split()
NOAPOS = {c.replace("'", "") for c in CONTR} - {"ill","id","well","were","shell","hell","wed","shed","its","lets","whos","yall"}
NOAPOS |= {"yall"}
bins = msgpack.load(gzip.open(wf), raw=False)
words, rank = {}, 0
v = json.load(open(valid))
for i, b in enumerate(bins[1:], 1):
    f = max(1, min(255, round(255 - (i - 100) * 0.42)))   # i is roughly centibels below 1.0
    for w in b:
        if not re.fullmatch(r"[a-z]+(?:'[a-z]+)?", w) or len(w) > 22: continue
        if w in NOAPOS: continue
        if len(w) == 1 and w not in "ai": continue
        rank += 1
        kind = v.get(w)
        if kind is None and rank > 25000: continue
        if rank > 120000: continue
        words[w] = (f, kind)
top = max(f for f, _ in words.values())
for c in CONTR:
    f = words.get(c, (150, None))[0]
    words[c] = (max(f, 165), "lower")
for c in ("i", "i'm", "i'll", "i've", "i'd"): words[c] = (words[c][0], "Cap")
for w in """gif gifs wifi omg tbh lmao lmfao idk idc ngl imo imho btw brb ttyl rn smh fyi asap dm dms pov iirc afaik irl jk np ty tysm wyd hbu
lol lmk tmrw app apps tiktok youtube insta snapchat discord spotify netflix google iphone airpods emoji emojis selfie vibe vibes yeet sus bruh bro bros
haha hahaha hehe yep yup nope nah yeah gonna wanna gotta kinda sorta lemme gimme dunno cuz tho thru pls plz thx""".split():
    f, k = words.get(w, (125, None)); words[w] = (max(f, 125), k or "lower")
root = {}; 
for w in words:
    n = root
    for ch in w: n = n.setdefault(ch, {})
nodes = [[0, 8, 0, 0, 0, 0]]; ids = {}
q = collections.deque([(root, 0, "")])
while q:
    n, idx, pre = q.popleft()
    if not n: continue
    nodes[idx][4] = len(nodes)
    ks = sorted(n)
    for j, ch in enumerate(ks):
        w = pre + ch; fl = 8 if j == len(ks) - 1 else 0; f = 0
        if w in words:
            f, kind = words[w]; fl |= 1; ids[w] = len(nodes)
            if kind and w not in BAD: fl |= 2
            if kind == "Cap": fl |= 4
        nodes.append([ord(ch), fl, f, f, 0, idx]); q.append((n[ch], len(nodes) - 1, w))
for i in range(len(nodes) - 1, 0, -1):
    n = nodes[i]
    if not n[1] & 2 and n[1] & 1 and n[4] == 0: n[3] = 1
    p = nodes[n[5]]; p[3] = max(p[3], n[3])
nxt = collections.defaultdict(list)
for line in open(big, encoding="utf-8-sig"):
    a, b, c = line.split()
    if a in ids and b in ids and nodes[ids[b]][1] & 2: nxt[a].append((int(c), b))
pairs = []
for a, l in nxt.items():
    l.sort(reverse=True); l = [ids[b] for _, b in l[:4]]
    if words[a][0] < 90: continue
    pairs.append((ids[a], l + [0] * (4 - len(l))))
pairs.sort()
with open(out + "/lexicon.bin", "wb") as f:
    f.write(b"FTH1" + struct.pack("<II", len(nodes), len(pairs)))
    for n in nodes: f.write(struct.pack("<BBBBII", *n))
    for a, l in pairs: f.write(struct.pack("<5I", a, *l))
K = json.load(open(kw)); G = json.load(open(groups)); res = []
for g in G:
    items = []
    for e in g["emojis"]:
        if float(e["emoji_version"]) > 16: continue
        ks = " ".join(dict.fromkeys(re.sub(r"[^a-z0-9 ]", " ", " ".join([e["name"]] + K.get(e["emoji"], [])).lower().replace("_", " ")).split()))
        items.append([e["emoji"], ks])
    res.append({"name": g["name"], "items": items})
json.dump(res, open(out + "/emoji.json", "w"), ensure_ascii=False, separators=(",", ":"))
print(len(words), "words", len(nodes), "nodes", len(pairs), "pairs", sum(len(r["items"]) for r in res), "emoji", "topfreq", top)
