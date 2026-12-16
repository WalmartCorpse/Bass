#!/usr/bin/env python3
"""plymouth-preview.py - check and preview a Plymouth script theme without booting.

Plymouth cannot run here (it needs a DRM console), so this is a small interpreter for
Plymouth's script language: the grammar of plymouth 24's script-parse.c / script-scan.c
(statements need ';', '#', '//' and '/* */' comments, 'fun', if/else, while, do-while,
for, return/break/continue, [] sets, '.' and '[]' indexing) and the parts of its
Sprite/Image/Window/Math/Plymouth API a theme uses, drawn with PIL.

It runs the theme's own script, so a preview shows the same images at the same
positions as the boot splash: frames are taken after N calls of the refresh function
(Plymouth calls it 50 times a second). Several displays are one canvas, as in
Plymouth's script plugin: the canvas is as big as the biggest display and every
display is centred in it.

It is stricter than Plymouth (which skips a bad line and carries on): calling
something that is not a function, arithmetic on NULL and an Image() that does not
load are errors, so a mistake shows up here instead of as a blank boot screen.

  plymouth-preview.py check THEME_DIR [--displays 2560x1080,1920x1080] [--frames 200]
      parse the script, check every Image("...") it names is in THEME_DIR, then run
      it for --frames refreshes on the given displays (and once more after a display
      hotplug). Exit 0 when all is well, 1 with the error otherwise.
  plymouth-preview.py render THEME_DIR --displays 2560x1080,1920x1080 --frames 0,50,100
      --out DIR [--event FRAME:password:PROMPT:BULLETS] [--event FRAME:normal]
      [--event FRAME:message:TEXT] [--event FRAME:hide-message:TEXT]
      writes DIR/frame-<N>-<WxH>.png for every display.

Used by tests/bats/branding.bats and scripts/make-splash.py --sheet.
"""

import argparse
import math
import os
import random
import re
import sys

try:
    from PIL import Image as PILImage, ImageDraw, ImageFont
except ImportError:  # parse-only use still works
    PILImage = None


class ScriptError(Exception):
    pass


# ---- scanner -------------------------------------------------------------------------

class Tok:
    __slots__ = ("kind", "value", "line", "col", "ws")

    def __init__(self, kind, value, line, col, ws):
        self.kind, self.value, self.line, self.col, self.ws = kind, value, line, col, ws

    def __repr__(self):
        return f"{self.kind}:{self.value!r}@{self.line}:{self.col}"


ID1 = set("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz_")
IDN = ID1 | set("0123456789")


def scan(src, name="script"):
    """Tokens as script-scan.c makes them. Only ' ', '\\n' and '\\t' are whitespace."""
    toks, i, line, col, n = [], 0, 1, 0, len(src)

    def err(msg):
        raise ScriptError(f"{name}:{line}:{col}: {msg}")

    while True:
        ws = 0
        while i < n and src[i] in " \n\t":
            if src[i] == "\n":
                line, col = line + 1, 0
            else:
                col += 1
            i += 1
            ws += 1
        if i >= n:
            toks.append(Tok("eof", None, line, col, ws))
            return toks
        c, start_line, start_col = src[i], line, col
        nxt = src[i + 1] if i + 1 < n else ""
        if c in ID1:
            j = i + 1
            while j < n and src[j] in IDN:
                j += 1
            toks.append(Tok("id", src[i:j], line, col, ws))
            col += j - i
            i = j
            continue
        if c.isdigit() and c in "0123456789":
            j = i
            while j < n and src[j] in "0123456789":
                j += 1
            if j < n and src[j] == ".":
                j += 1
                while j < n and src[j] in "0123456789":
                    j += 1
                toks.append(Tok("num", float(src[i:j].rstrip(".") or 0), line, col, ws))
            else:
                toks.append(Tok("num", float(int(src[i:j])), line, col, ws))
            col += j - i
            i = j
            continue
        if c == '"':
            j, out = i + 1, []
            while True:
                if j >= n:
                    err("End of file before end of string")
                ch = src[j]
                if ch == '"':
                    break
                if ch == "\n":
                    err("Line terminator before end of string")
                if ch == "\\" and j + 1 < n:
                    j += 1
                    ch = {"n": "\n", "e": "\x1b", "0": "\0", '"': '"'}.get(src[j], src[j])
                out.append(ch)
                j += 1
            toks.append(Tok("str", "".join(out), line, col, ws))
            col += j + 1 - i
            i = j + 1
            continue
        if c == "#" or (c == "/" and nxt == "/"):
            while i < n and src[i] != "\n":
                i += 1
            continue  # comments are skipped like whitespace
        if c == "/" and nxt == "*":
            depth, i, col = 1, i + 2, col + 2
            while depth:
                if i >= n:
                    err("End of file before end of comment")
                if src[i] == "/" and i + 1 < n and src[i + 1] == "*":
                    depth, i, col = depth + 1, i + 2, col + 2
                elif src[i] == "*" and i + 1 < n and src[i + 1] == "/":
                    depth, i, col = depth - 1, i + 2, col + 2
                else:
                    if src[i] == "\n":
                        line, col = line + 1, -1
                    i, col = i + 1, col + 1
            continue
        if c == "\r":
            err("carriage return in script (Plymouth reads it as a symbol)")
        toks.append(Tok("sym", c, start_line, start_col, ws))
        i, col = i + 1, col + 1


# ---- parser (script-parse.c) -----------------------------------------------------------

LTR = [  # (symbol, node, precedence); -1 = must not be consumed here
    ("||", "or", 1), ("&&", "and", 2), ("==", "eq", 3), ("!=", "ne", 3), (">=", "ge", 4),
    ("<=", "le", 4), ("+=", None, -1), ("-=", None, -1), ("*=", None, -1), ("/=", None, -1),
    ("%=", None, -1), ("|=", None, -1), ("|", "extend", 0), (">", "gt", 4), ("<", "lt", 4),
    ("+", "plus", 5), ("-", "minus", 5), ("*", "mul", 6), ("/", "div", 6), ("%", "mod", 6),
]
ASSIGN = [("+=", "+="), ("-=", "-="), ("*=", "*="), ("/=", "/="), ("%=", "%="), ("|=", "|="), ("=", "=")]
PRE = [("++", "preinc"), ("+", "pos"), ("--", "predec"), ("-", "neg"), ("!", "not")]
POST = [("++", "postinc"), ("--", "postdec")]


class Parser:
    def __init__(self, toks, name):
        self.t, self.p, self.name = toks, 0, name

    @property
    def cur(self):
        return self.t[self.p]

    def peek(self):
        return self.t[min(self.p + 1, len(self.t) - 1)]

    def adv(self):
        self.p += 1
        return self.cur

    def err(self, msg):
        c = self.cur
        raise ScriptError(f"{self.name}:{c.line}:{c.col}: {msg} (at {c.value!r})")

    def is_sym(self, s):
        return self.cur.kind == "sym" and self.cur.value == s

    def is_id(self, s):
        return self.cur.kind == "id" and self.cur.value == s

    def lookup(self, table):
        """First table entry matching the current symbol(s); 2-char symbols must touch."""
        c, nx = self.cur, self.peek()
        if c.kind != "sym":
            return None
        for entry in table:
            sym = entry[0]
            if c.value != sym[0]:
                continue
            if len(sym) == 2 and not (nx.kind == "sym" and nx.value == sym[1] and nx.ws == 0):
                continue
            return entry
        return None

    def skip(self, sym):
        for _ in sym:
            self.adv()

    # expressions
    def exp(self):
        lhs = self.ltr(0)
        if lhs is None:
            return None
        e = self.lookup(ASSIGN)
        if not e:
            return lhs
        self.skip(e[0])
        rhs = self.exp()
        if rhs is None:
            self.err("An invalid RHS of an assign")
        return ("assign", e[1], lhs, rhs)

    def ltr(self, prec):
        if prec > 6:
            return self.post()
        e = self.ltr(prec + 1)
        if e is None:
            return None
        while True:
            entry = self.lookup(LTR)
            if not entry or entry[2] != prec:
                return e
            self.skip(entry[0])
            rhs = self.ltr(prec + 1)
            if rhs is None:
                self.err("An invalid RHS of an operation")
            e = ("bin", entry[1], e, rhs)

    def post(self):
        e = self.pre()
        while True:
            entry = self.lookup(POST)
            if not entry:
                return e
            e = ("unary", entry[1], e)
            self.skip(entry[0])

    def pre(self):
        entry = self.lookup(PRE)
        if not entry:
            return self.pi()
        self.skip(entry[0])
        return ("unary", entry[1], self.pre())

    def args(self, close):
        out = []
        self.adv()
        while not self.is_sym(close):
            a = self.exp()
            out.append(a)
            if self.is_sym(close):
                break
            if not self.is_sym(","):
                self.err(f"parameters should be separated with a ',' and terminated with a '{close}'")
            self.adv()
        self.adv()
        return out

    def pi(self):
        e = self.tm()
        while self.cur.kind == "sym":
            if self.is_sym("("):
                line = self.cur.line
                e = ("call", e, self.args(")"), line)
            elif self.is_sym("."):
                self.adv()
                if self.cur.kind != "id":
                    self.err("A dot based hash index must be an identifier")
                e = ("index", e, ("str", self.cur.value))
                self.adv()
            elif self.is_sym("["):
                self.adv()
                key = self.exp()
                if key is None:
                    self.err("Expected a valid index expression")
                if not self.is_sym("]"):
                    self.err("Expected a ']' to terminate the index expression")
                self.adv()
                e = ("index", e, key)
            else:
                break
        return e

    def tm(self):
        c = self.cur
        if c.kind == "num":
            self.adv()
            return ("num", c.value)
        if c.kind == "str":
            self.adv()
            return ("str", c.value)
        if c.kind == "id":
            if c.value == "fun":
                self.adv()
                return ("fundef", self.fundef())
            self.adv()
            special = {"NULL": ("null",), "INFINITY": ("num", math.inf), "NAN": ("num", math.nan),
                       "global": ("global",), "local": ("local",), "this": ("this",)}
            return special.get(c.value, ("var", c.value, c.line))
        if self.is_sym("["):
            return ("set", self.args("]"))
        if self.is_sym("("):
            self.adv()
            e = self.exp()
            if e is None:
                self.err("Expected valid contents of bracketed expression")
            if not self.is_sym(")"):
                self.err("Expected bracketed block to be terminated with a ')'")
            self.adv()
            return e
        return None

    def fundef(self):
        if not self.is_sym("("):
            self.err("Function declaration requires parameters to be declared within '(' brackets")
        params = []
        self.adv()
        while not self.is_sym(")"):
            if self.cur.kind != "id":
                self.err("Function declaration parameters must be valid identifiers")
            params.append(self.cur.value)
            self.adv()
            if self.is_sym(")"):
                break
            if not self.is_sym(","):
                self.err("Function declaration parameters must separated with ',' and terminated with a ')'")
            self.adv()
        self.adv()
        body = self.op()
        if body is None:
            self.err("function without a body")
        return (params, body)

    # statements
    def cond_exp(self, what):
        if not self.is_sym("("):
            self.err(f"Expected a '(' at the start of a {what} block")
        self.adv()
        e = self.exp()
        if e is None:
            self.err("Expected a valid condition expression")
        if not self.is_sym(")"):
            self.err(f"Expected a ')' at the end of a {what} block")
        self.adv()
        return e

    def semi(self):
        if not self.is_sym(";"):
            self.err("Expected ';' after an expression")
        self.adv()

    def op(self):
        c = self.cur
        if self.is_sym("{"):
            self.adv()
            body = self.op_list()
            if not self.is_sym("}"):
                self.err("Expected a '}' to terminate the operation block")
            self.adv()
            return ("block", body)
        if c.kind == "id" and c.value in ("if", "while"):
            self.adv()
            cond = self.cond_exp("condition")
            then = self.op()
            other = None
            if c.value == "if" and self.is_id("else"):
                self.adv()
                other = self.op()
            return (c.value, cond, then, other)
        if c.kind == "id" and c.value == "do":
            self.adv()
            body = self.op()
            if not self.is_id("while"):
                self.err("Expected a 'while' after a 'do' block")
            self.adv()
            cond = self.cond_exp("do-while condition")
            self.semi()
            return ("dowhile", cond, body)
        if c.kind == "id" and c.value == "for":
            self.adv()
            if not self.is_sym("("):
                self.err("Expected a '(' at the start of a condition block")
            self.adv()
            first = self.exp()
            if first is None:
                self.err("Expected a valid first expression")
            if not self.is_sym(";"):
                self.err("Expected a ';' after the first 'for' expression")
            self.adv()
            cond = self.exp()
            if cond is None:
                self.err("Expected a valid condition expression")
            if not self.is_sym(";"):
                self.err("Expected a ';' after the 'for' condition")
            self.adv()
            last = self.exp()
            if last is None:
                self.err("Expected a valid last expression")
            if not self.is_sym(")"):
                self.err("Expected a ')' at the end of a for block")
            self.adv()
            return ("for", first, cond, last, self.op())
        if c.kind == "id" and c.value in ("return", "fail", "break", "continue"):
            self.adv()
            e = self.exp() if c.value == "return" else None
            self.semi()
            return (c.value, e)
        if c.kind == "id" and c.value == "fun":
            self.adv()
            if self.cur.kind != "id":
                self.err("A function declaration requires a valid name")
            name = self.cur.value
            self.adv()
            return ("expr", ("assign", "=", ("var", name, c.line), ("fundef", self.fundef())))
        e = self.exp()
        if e is None:
            return None
        self.semi()
        return ("expr", e)

    def op_list(self):
        out = []
        while True:
            o = self.op()
            if o is None:
                return out
            out.append(o)


def parse(src, name="script"):
    p = Parser(scan(src, name), name)
    ops = p.op_list()
    if p.cur.kind != "eof":
        p.err("Unparsed characters at end of file")
    return ("block", ops)


# ---- runtime -------------------------------------------------------------------------

class Hash(dict):
    """A script hash. 'call' makes it callable (Sprite(...), Image(...))."""
    call = None


class Function:
    def __init__(self, params, body):
        self.params, self.body = params, body


class Native:
    def __init__(self, fn, name):
        self.fn, self.name = fn, name


class Return(Exception):
    def __init__(self, value):
        self.value = value


class Break(Exception):
    pass


class Continue(Exception):
    pass


def fmt(v):
    if v is None:
        return "#NULL"
    if isinstance(v, float):
        return "%g" % v
    if isinstance(v, str):
        return v
    return "#(obj)"


def truthy(v):
    if v is None:
        return False
    if isinstance(v, float):
        return v != 0.0
    if isinstance(v, str):
        return v != ""
    return True


class Interp:
    def __init__(self, strict=True):
        self.glob = Hash()
        self.strict = strict

    def fail(self, msg):
        if self.strict:
            raise ScriptError(msg)

    def num(self, v, what):
        if isinstance(v, float):
            return v
        self.fail(f"{what}: number expected, got {fmt(v)}")
        return 0.0

    # lvalues: (container, key)
    def lvalue(self, e, local, this):
        k = e[0]
        if k == "var":
            name = e[1]
            for scope in (local, this if isinstance(this, Hash) else None, self.glob):
                if scope is not None and name in scope:
                    return scope, name
            local[name] = None
            return local, name
        if k == "index":
            base = e[1]
            if base[0] in ("global", "local", "this"):
                cont = {"global": self.glob, "local": local, "this": this}[base[0]]
            else:
                bc, bk = self.lvalue(base, local, this) if base[0] in ("var", "index") else (None, None)
                if bc is not None:
                    cont = bc[bk]
                    if cont is None:  # autovivify, as script_obj_hash_get_element does
                        cont = bc[bk] = Hash()
                else:
                    cont = self.ev(base, local, this)
            key = self.ev(e[2], local, this)
            key = fmt(key)
            if not isinstance(cont, Hash):
                if isinstance(cont, NativeObj):
                    return cont, key
                self.fail(f"index '{key}' of a non-hash value {fmt(cont)}")
                return Hash(), key
            if key not in cont:
                cont[key] = None
            return cont, key
        self.fail(f"not assignable: {e[0]}")
        return Hash(), "_"

    def get(self, cont, key):
        if isinstance(cont, NativeObj):
            return cont.attr(key)
        return cont.get(key)

    def ev(self, e, local, this):
        k = e[0]
        if k == "num":
            return e[1]
        if k == "str":
            return e[1]
        if k == "null":
            return None
        if k == "global":
            return self.glob
        if k == "local":
            return local
        if k == "this":
            return this
        if k == "var":
            name = e[1]
            for scope in (local, this if isinstance(this, Hash) else None, self.glob):
                if scope is not None and name in scope:
                    return scope[name]
            return None
        if k == "index":
            base = self.ev(e[1], local, this)
            key = fmt(self.ev(e[2], local, this))
            if isinstance(base, NativeObj):
                return base.attr(key)
            if isinstance(base, Hash):
                return base.get(key)
            return None
        if k == "set":
            h = Hash()
            for i, a in enumerate(e[1]):
                h[str(i)] = self.ev(a, local, this)
            return h
        if k == "fundef":
            return Function(*e[1])
        if k == "call":
            fexp = e[1]
            if fexp[0] == "index":
                obj = self.ev(fexp[1], local, this)
                key = fmt(self.ev(fexp[2], local, this))
                fn = obj.attr(key) if isinstance(obj, NativeObj) else (obj.get(key) if isinstance(obj, Hash) else None)
                new_this = obj
            else:
                fn = self.ev(fexp, local, this)
                new_this = None
            args = [self.ev(a, local, this) for a in e[2]]
            return self.call(fn, args, new_this, f"line {e[3]}")
        if k == "assign":
            op, lhs, rhs = e[1], e[2], e[3]
            cont, key = self.lvalue(lhs, local, this)
            val = self.ev(rhs, local, this)
            if op != "=":
                cur = self.get(cont, key)
                if op == "|=":
                    val = val  # extend: not used by themes here
                else:
                    val = self.arith(op[0], cur, val)
            if isinstance(cont, NativeObj):
                self.fail(f"cannot assign to {key} of a native object")
            else:
                cont[key] = val
            return val
        if k == "bin":
            op = e[1]
            if op == "and":
                a = self.ev(e[2], local, this)
                return 1.0 if truthy(a) and truthy(self.ev(e[3], local, this)) else 0.0
            if op == "or":
                a = self.ev(e[2], local, this)
                return 1.0 if truthy(a) or truthy(self.ev(e[3], local, this)) else 0.0
            a, b = self.ev(e[2], local, this), self.ev(e[3], local, this)
            if op in ("eq", "ne", "lt", "gt", "le", "ge"):
                return self.compare(op, a, b)
            if op == "extend":
                return a
            return self.arith({"plus": "+", "minus": "-", "mul": "*", "div": "/", "mod": "%"}[op], a, b)
        if k == "unary":
            op = e[1]
            if op in ("preinc", "predec", "postinc", "postdec"):
                cont, key = self.lvalue(e[2], local, this)
                old = self.num(self.get(cont, key), f"{op} of {key}")
                new = old + (1 if "inc" in op else -1)
                cont[key] = new
                return new if op.startswith("pre") else old
            v = self.ev(e[2], local, this)
            if op == "not":
                return 0.0 if truthy(v) else 1.0
            if op == "neg":
                return -self.num(v, "negation")
            return v
        raise ScriptError(f"unknown expression {k}")

    def arith(self, op, a, b):
        if isinstance(a, float) and isinstance(b, float):
            if op == "+":
                return a + b
            if op == "-":
                return a - b
            if op == "*":
                return a * b
            if op == "/":
                if b == 0:
                    self.fail("division by zero")
                    return math.inf
                return a / b
            if op == "%":
                if b == 0:
                    self.fail("modulo by zero")
                    return math.nan
                return math.fmod(a, b)
        if op == "+" and (isinstance(a, str) or isinstance(b, str)):
            return fmt(a) + fmt(b)
        self.fail(f"'{op}' on {fmt(a)} and {fmt(b)}")
        return None

    def compare(self, op, a, b):
        if isinstance(a, float) and isinstance(b, float):
            r = (a > b) - (a < b)
        elif isinstance(a, str) and isinstance(b, str):
            r = (a > b) - (a < b)
        elif a is None and b is None:
            r = 0
        elif op in ("eq", "ne"):
            r = 0 if a is b else 1
        else:
            self.fail(f"comparing {fmt(a)} and {fmt(b)}")
            r = 1
        return 1.0 if {"eq": r == 0, "ne": r != 0, "lt": r < 0, "gt": r > 0,
                       "le": r <= 0, "ge": r >= 0}[op] else 0.0

    def call(self, fn, args, this=None, where=""):
        if isinstance(fn, Hash) and fn.call is not None:
            fn = fn.call
        if isinstance(fn, Native):
            return fn.fn(this, *args)
        if isinstance(fn, Function):
            local = Hash()
            for i, p in enumerate(fn.params):
                local[p] = args[i] if i < len(args) else None
            try:
                self.run(fn.body, local, this)
            except Return as r:
                return r.value
            return None
        self.fail(f"{where}: calling {fmt(fn)}, which is not a function")
        return None

    def run(self, o, local, this):
        k = o[0]
        if k == "block":
            for sub in o[1]:
                self.run(sub, local, this)
        elif k == "expr":
            self.ev(o[1], local, this)
        elif k == "if":
            if truthy(self.ev(o[1], local, this)):
                self.run(o[2], local, this)
            elif o[3] is not None:
                self.run(o[3], local, this)
        elif k == "while":
            while truthy(self.ev(o[1], local, this)):
                try:
                    self.run(o[2], local, this)
                except Break:
                    break
                except Continue:
                    continue
        elif k == "dowhile":
            while True:
                try:
                    self.run(o[2], local, this)
                except Break:
                    break
                except Continue:
                    pass
                if not truthy(self.ev(o[1], local, this)):
                    break
        elif k == "for":
            self.ev(o[1], local, this)
            while truthy(self.ev(o[2], local, this)):
                try:
                    self.run(o[4], local, this)
                except Break:
                    break
                except Continue:
                    pass
                self.ev(o[3], local, this)
        elif k == "return":
            raise Return(self.ev(o[1], local, this) if o[1] is not None else None)
        elif k == "break":
            raise Break()
        elif k == "continue":
            raise Continue()
        elif k == "fail":
            raise ScriptError("script 'fail'")
        else:
            raise ScriptError(f"unknown statement {k}")


# ---- Plymouth's library, drawn with PIL --------------------------------------------------

class NativeObj:
    methods = {}

    def attr(self, key):
        m = self.methods.get(key)
        return Native(lambda this, *a, _m=m: _m(this, *a), key) if m else None


class ImageObj(NativeObj):
    def __init__(self, im):
        self.im = im  # PIL RGBA

    @staticmethod
    def _new(sim, name):
        path = os.path.join(sim.image_dir, name)
        sim.images_loaded.add(name)
        if not os.path.isfile(path):
            sim.interp.fail(f"Image(\"{name}\"): {path} does not exist")
            return None
        return ImageObj(PILImage.open(path).convert("RGBA"))

    def scale(self, w, h):
        w, h = int(w), int(h)
        if w <= 0 or h <= 0:
            raise ScriptError(f"Image.Scale to {w}x{h}")
        return ImageObj(self.im.resize((w, h), PILImage.BILINEAR))

    def crop(self, x, y, w, h):
        x, y, w, h = int(x), int(y), int(w), int(h)
        if w <= 0 or h <= 0:
            raise ScriptError(f"Image.Crop to {w}x{h}")
        out = PILImage.new("RGBA", (w, h), (0, 0, 0, 0))
        out.paste(self.im, (-x, -y))
        return ImageObj(out)

    def rotate(self, angle):
        return ImageObj(self.im.rotate(-math.degrees(angle), resample=PILImage.BILINEAR))


ImageObj.methods = {
    "GetWidth": lambda this: float(this.im.width),
    "GetHeight": lambda this: float(this.im.height),
    "Scale": lambda this, w, h: this.scale(w, h),
    "Crop": lambda this, x, y, w, h: this.crop(x, y, w, h),
    "Rotate": lambda this, a: this.rotate(a),
}


class SpriteObj(NativeObj):
    def __init__(self, sim, image=None):
        self.image, self.x, self.y, self.z, self.opacity = image, 0.0, 0.0, 0.0, 1.0
        self.image_sets = 0       # Plymouth redraws a sprite on every SetImage, same image or not
        self.order = len(sim.sprites)
        sim.sprites.append(self)

    def set_image(self, img):
        if img is not None and not isinstance(img, ImageObj):
            raise ScriptError(f"Sprite.SetImage with {fmt(img)}")
        self.image = img
        self.image_sets += 1


def _setter(attr):
    def f(this, v):
        if not isinstance(v, float):
            raise ScriptError(f"Sprite.Set{attr.upper()} with {fmt(v)}")
        setattr(this, attr, v)
    return f


SpriteObj.methods = {
    "SetImage": lambda this, img: this.set_image(img),
    "GetImage": lambda this: this.image,
    "SetX": _setter("x"), "SetY": _setter("y"), "SetZ": _setter("z"),
    "GetX": lambda this: this.x, "GetY": lambda this: this.y, "GetZ": lambda this: this.z,
    "SetOpacity": _setter("opacity"),
    "GetOpacity": lambda this: this.opacity,
    "SetPosition": lambda this, x, y, z=None: (_setter("x")(this, x), _setter("y")(this, y),
                                               _setter("z")(this, z) if z is not None else None, None)[-1],
}

CALLBACKS = {
    "SetRefreshFunction": "refresh", "SetBootProgressFunction": "boot_progress",
    "SetRootMountedFunction": "root_mounted", "SetKeyboardInputFunction": "keyboard",
    "SetUpdateStatusFunction": "update_status", "SetDisplayNormalFunction": "normal",
    "SetDisplayPasswordFunction": "password", "SetDisplayQuestionFunction": "question",
    "SetDisplayPromptFunction": "prompt", "SetDisplayHotplugFunction": "hotplug",
    "SetValidateInputFunction": "validate", "SetDisplayMessageFunction": "message",
    "SetMessageFunction": "message", "SetHideMessageFunction": "hide_message",
    "SetQuitFunction": "quit", "SetSystemUpdateFunction": "system_update",
}


class Sim:
    """One Plymouth run: the script, its sprites and the displays it draws on."""

    def __init__(self, theme_dir, displays, strict=True):
        self.theme_dir = os.path.abspath(theme_dir)
        conf = read_theme(self.theme_dir)
        self.image_dir = self.theme_dir  # ImageDir is the installed copy of this dir
        self.script_path = os.path.join(self.theme_dir, os.path.basename(conf["ScriptFile"]))
        self.interp = Interp(strict)
        self.sprites, self.callbacks, self.images_loaded = [], {}, set()
        self.top = self.bottom = (0.0, 0.0, 0.0)
        self.refresh_rate = 50.0
        self.frame = 0
        self.set_displays(displays)
        self._install()
        with open(self.script_path, encoding="utf-8") as f:
            self.program = parse(f.read(), self.script_path)
        self.interp.run(self.program, self.interp.glob, None)

    def set_displays(self, displays):
        self.displays = list(displays)
        self.max_w = max(w for w, _ in self.displays)
        self.max_h = max(h for _, h in self.displays)
        self.offsets = [((self.max_w - w) // 2, (self.max_h - h) // 2) for w, h in self.displays]

    def _install(self):
        g, interp = self.interp.glob, self.interp

        def nat(fn, name):
            return Native(fn, name)

        def disp(i):
            if i is None:
                return None
            i = int(i)
            return i if 0 <= i < len(self.displays) else -1

        def win_w(this, i=None):
            d = disp(i)
            return float(self.max_w) if d is None else (None if d < 0 else float(self.displays[d][0]))

        def win_h(this, i=None):
            d = disp(i)
            return float(self.max_h) if d is None else (None if d < 0 else float(self.displays[d][1]))

        def win_x(this, i=None):
            d = disp(i)
            return float(max(o[0] for o in self.offsets)) if d is None else (None if d < 0 else float(self.offsets[d][0]))

        def win_y(this, i=None):
            d = disp(i)
            return float(max(o[1] for o in self.offsets)) if d is None else (None if d < 0 else float(self.offsets[d][1]))

        def colour(attr):
            def f(this, r, gg, b):
                setattr(self, attr, (interp.num(r, "red"), interp.num(gg, "green"), interp.num(b, "blue")))
            return f

        window = Hash(GetWidth=nat(win_w, "GetWidth"), GetHeight=nat(win_h, "GetHeight"),
                      GetX=nat(win_x, "GetX"), GetY=nat(win_y, "GetY"),
                      SetBackgroundTopColor=nat(colour("top"), "top"),
                      SetBackgroundBottomColor=nat(colour("bottom"), "bottom"))
        g["Window"] = window

        def text(this, s, r=1.0, gg=1.0, b=1.0, a=1.0, font=None, align=None):
            s = fmt(s)
            size = 16
            if isinstance(font, str):
                m = re.search(r"(\d+)\s*$", font)
                size = int(m.group(1)) * 4 // 3 if m else size
            try:
                f = ImageFont.load_default(size=size)
            except TypeError:
                f = ImageFont.load_default()
            box = ImageDraw.Draw(PILImage.new("RGBA", (1, 1))).multiline_textbbox((0, 0), s, font=f)
            im = PILImage.new("RGBA", (max(1, box[2]), max(1, box[3])), (0, 0, 0, 0))
            ImageDraw.Draw(im).multiline_text((0, 0), s, font=f, fill=(
                int(255 * min(max(r, 0), 1)), int(255 * min(max(gg, 0), 1)),
                int(255 * min(max(b, 0), 1)), int(255 * min(max(a if isinstance(a, float) else 1.0, 0), 1))))
            return ImageObj(im)

        image = Hash(Text=nat(text, "Text"))
        image.call = nat(lambda this, name: ImageObj._new(self, fmt(name)), "Image")
        g["Image"] = image

        sprite = Hash()
        sprite.call = nat(lambda this, img=None: SpriteObj(self, img), "Sprite")
        g["Sprite"] = sprite

        def math1(fn):
            return nat(lambda this, v: fn(interp.num(v, "Math")), "Math")

        g["Math"] = Hash(
            Cos=math1(math.cos), Sin=math1(math.sin), Tan=math1(math.tan), Sqrt=math1(math.sqrt),
            Int=math1(lambda v: float(math.floor(v))), Abs=math1(abs),
            ATan2=nat(lambda this, a, b: math.atan2(a, b), "ATan2"),
            Min=nat(lambda this, a, b: a if interp.num(a, "Min") < interp.num(b, "Min") else b, "Min"),
            Max=nat(lambda this, a, b: a if interp.num(a, "Max") > interp.num(b, "Max") else b, "Max"),
            Clamp=nat(lambda this, v, lo, hi: lo if v < lo else (hi if v > hi else v), "Clamp"),
            Random=nat(lambda this: self.rng.random(), "Random"),
            Pi=math.pi)
        self.rng = random.Random(0)

        plymouth = Hash()
        for api, cb in CALLBACKS.items():
            plymouth[api] = nat(lambda this, fn, _cb=cb: self.callbacks.__setitem__(_cb, fn), api)
        plymouth["SetRefreshRate"] = nat(lambda this, v: setattr(self, "refresh_rate", v), "SetRefreshRate")
        plymouth["GetMode"] = nat(lambda this: "boot", "GetMode")
        plymouth["GetCapslockState"] = nat(lambda this: 0.0, "GetCapslockState")
        g["Plymouth"] = plymouth

    # events, as plugin.c sends them
    def fire(self, cb, *args):
        fn = self.callbacks.get(cb)
        if fn is not None:
            self.interp.call(fn, [a if not isinstance(a, int) else float(a) for a in args], None, cb)

    def refresh(self):
        self.fire("refresh")
        self.frame += 1

    def hotplug(self, displays):
        self.set_displays(displays)
        self.fire("hotplug")

    # drawing (script_lib_sprite_refresh: background gradient, then sprites by z)
    def render(self):
        out = []
        live = sorted(self.sprites, key=lambda s: (s.z, s.order))
        for (w, h), (ox, oy) in zip(self.displays, self.offsets):
            ys = [i / max(h - 1, 1) for i in range(h)]
            grad = PILImage.new("RGB", (1, h))
            grad.putdata([tuple(int(round(255 * (t + (b - t) * f))) for t, b in zip(self.top, self.bottom))
                          for f in ys])
            canvas = grad.resize((w, h)).convert("RGBA")
            for s in live:
                if s.image is None or s.opacity <= 0:
                    continue
                im = s.image.im
                if s.opacity < 1:
                    a = im.getchannel("A").point(lambda v, o=s.opacity: int(v * o + 0.5))
                    im = im.copy()
                    im.putalpha(a)
                layer = PILImage.new("RGBA", (w, h), (0, 0, 0, 0))
                layer.paste(im, (int(s.x) - ox, int(s.y) - oy))
                canvas = PILImage.alpha_composite(canvas, layer)
            out.append(canvas.convert("RGB"))
        return out


def read_theme(theme_dir):
    files = [f for f in os.listdir(theme_dir) if f.endswith(".plymouth")]
    if len(files) != 1:
        raise ScriptError(f"{theme_dir}: expected one .plymouth file, found {files}")
    conf = {}
    with open(os.path.join(theme_dir, files[0]), encoding="utf-8") as f:
        for line in f:
            m = re.match(r"\s*(\w+)\s*=\s*(.*?)\s*$", line)
            if m:
                conf[m.group(1)] = m.group(2)
    if conf.get("ModuleName") != "script" or "ScriptFile" not in conf:
        raise ScriptError(f"{files[0]}: not a script theme")
    return conf


def parse_sizes(text):
    out = []
    for part in text.split(","):
        m = re.fullmatch(r"(\d+)x(\d+)", part.strip())
        if not m:
            raise SystemExit(f"bad size: {part}")
        out.append((int(m.group(1)), int(m.group(2))))
    return out


def run_events(sim, events, upto, want, cb):
    """Advance sim to frame 'upto', firing events and calling cb(frame) at wanted frames."""
    for f in range(upto + 1):
        for ev in events.get(f, []):
            kind, args = ev[0], ev[1:]
            if kind == "password":
                sim.fire("password", args[0], float(args[1]) if len(args) > 1 else 0.0)
            elif kind == "normal":
                sim.fire("normal")
            elif kind == "message":
                sim.fire("message", args[0])
            elif kind == "hide-message":
                sim.fire("hide_message", args[0])
            elif kind == "hotplug":
                sim.hotplug(parse_sizes(args[0]))
            else:
                raise SystemExit(f"unknown event {kind}")
        if f in want:
            cb(f)
        sim.refresh()


def parse_events(items):
    events = {}
    for it in items or []:
        parts = it.split(":")
        events.setdefault(int(parts[0]), []).append(parts[1:])
    return events


def check(theme_dir, displays, frames):
    conf = read_theme(theme_dir)
    script = os.path.join(theme_dir, os.path.basename(conf["ScriptFile"]))
    with open(script, encoding="utf-8") as f:
        src = f.read()
    parse(src, script)
    for name in sorted(set(re.findall(r'Image\("([^"]*)"\)', src))):
        if not os.path.isfile(os.path.join(theme_dir, name)):
            raise ScriptError(f'Image("{name}") is not in {theme_dir}')
    if PILImage is None:
        return
    sim = Sim(theme_dir, displays[:1])
    events = {5: [["message", "Checking disk"]], 10: [["password", "Passphrase", "3"]],
              20: [["normal"]], 25: [["hide-message", "Checking disk"]]}
    if len(displays) > 1:
        events.setdefault(30, []).append(["hotplug", ",".join(f"{w}x{h}" for w, h in displays)])
    run_events(sim, events, frames, set(), lambda f: None)
    sim.render()


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("mode", choices=["check", "render"])
    ap.add_argument("theme_dir")
    ap.add_argument("--displays", default="2560x1080,1920x1080")
    ap.add_argument("--frames", default="200")
    ap.add_argument("--out")
    ap.add_argument("--event", action="append")
    a = ap.parse_args(argv)
    displays = parse_sizes(a.displays)
    try:
        if a.mode == "check":
            check(a.theme_dir, displays, int(a.frames))
            print("ok")
            return 0
        if not a.out:
            ap.error("render needs --out")
        os.makedirs(a.out, exist_ok=True)
        want = {int(x) for x in a.frames.split(",")}
        sim = Sim(a.theme_dir, displays)

        def save(f):
            for (w, h), im in zip(sim.displays, sim.render()):
                p = os.path.join(a.out, f"frame-{f}-{w}x{h}.png")
                im.save(p)
                print(p)

        run_events(sim, parse_events(a.event), max(want), want, save)
        return 0
    except ScriptError as e:
        print(f"plymouth-preview: {e}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
