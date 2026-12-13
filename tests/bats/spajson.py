#!/usr/bin/env python3
"""Tiny SPA-JSON (PipeWire config) parser for tests: prints the file as JSON.
Relaxed JSON: unquoted keys/values, '=' or ':' separators, optional commas, # comments."""
import json, re, sys

def tokens(text):
    i, n = 0, len(text)
    while i < n:
        c = text[i]
        if c in " \t\r\n,":
            i += 1
        elif c == "#":
            while i < n and text[i] != "\n":
                i += 1
        elif c in "{}[]=:":
            yield c; i += 1
        elif c == '"':
            j = i + 1; out = ""
            while text[j] != '"':
                if text[j] == "\\":
                    j += 1
                out += text[j]; j += 1
            yield ("s", out); i = j + 1
        else:
            j = i
            while j < n and text[j] not in " \t\r\n,{}[]=:\"#":
                j += 1
            yield ("w", text[i:j]); i = j

def value(t, tok):
    if tok == "{": return obj(t, "}")
    if tok == "[":
        out = []
        for x in t:
            if x == "]": return out
            out.append(value(t, x))
        raise SyntaxError("unclosed [")
    if isinstance(tok, tuple):
        v = tok[1]
        if tok[0] == "w":
            if re.fullmatch(r"-?\d+(\.\d+)?", v): return float(v) if "." in v else int(v)
            if v in ("true", "false"): return v == "true"
            if v == "null": return None
        return v
    raise SyntaxError("unexpected %r" % (tok,))

def obj(t, end):
    out = {}
    for k in t:
        if k == end: return out
        if not isinstance(k, tuple): raise SyntaxError("bad key %r" % (k,))
        sep = next(t)
        if sep not in ("=", ":"): raise SyntaxError("expected = after %s" % k[1])
        out[k[1]] = value(t, next(t))
    if end is None: return out
    raise SyntaxError("unclosed {")

t = tokens(open(sys.argv[1]).read())
print(json.dumps(obj(t, None)))
