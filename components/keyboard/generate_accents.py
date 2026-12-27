#!/usr/bin/env python3
"""Generate accents.XCompose: US International dead keys limited to the
accents Portuguese (Brazil), Spanish and English use.

On the stock "us intl" layout, the quote, backtick, tilde and caret keys are
dead keys that combine with almost every letter: it's -> itś, "abc" -> äbc,
'c -> ć. This table keeps only the useful combinations and makes every other
key after a dead key type the symbol and the key, so no Space is needed.

Usage: generate_accents.py > accents.XCompose
"""

# Dead keysym -> (symbol it stands for, {second keysym: accented output}).
DEAD_KEYS = {
    "dead_acute": ("'", {
        "a": "á", "e": "é", "i": "í", "o": "ó", "u": "ú",
        "A": "Á", "E": "É", "I": "Í", "O": "Ó", "U": "Ú",
        "c": "ç", "C": "Ç",  # Portuguese cedilla, as on Windows US-International
    }),
    "dead_grave": ("`", {"a": "à", "A": "À"}),
    "dead_circumflex": ("^", {
        "a": "â", "e": "ê", "o": "ô", "A": "Â", "E": "Ê", "O": "Ô",
    }),
    "dead_tilde": ("~", {
        "a": "ã", "o": "õ", "n": "ñ", "A": "Ã", "O": "Õ", "N": "Ñ",
    }),
    "dead_diaeresis": ('"', {"u": "ü", "U": "Ü"}),
}

# Every other key a dead key can be followed by on a US keyboard, with the
# character it types.
PUNCTUATION = {
    "exclam": "!", "at": "@", "numbersign": "#", "dollar": "$",
    "percent": "%", "ampersand": "&", "asterisk": "*", "parenleft": "(",
    "parenright": ")", "minus": "-", "underscore": "_", "equal": "=",
    "plus": "+", "bracketleft": "[", "braceleft": "{", "bracketright": "]",
    "braceright": "}", "backslash": "\\", "bar": "|", "semicolon": ";",
    "colon": ":", "comma": ",", "less": "<", "period": ".", "greater": ">",
    "slash": "/", "question": "?", "apostrophe": "'", "quotedbl": '"',
    "grave": "`", "asciitilde": "~", "asciicircum": "^",
}
LETTERS_AND_DIGITS = {c: c for c in
                      "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789"}
DEAD_AS_SECOND = {name: symbol for name, (symbol, _) in DEAD_KEYS.items()}


def quote(text):
    return '"' + text.replace("\\", "\\\\").replace('"', '\\"') + '"'


def lines():
    yield "# Managed by omarchy-gaming-setup (components/keyboard). Do not edit:"
    yield "# regenerate with generate_accents.py."
    yield "#"
    yield "# US International dead keys for Portuguese, Spanish and English:"
    yield "#   'a á  'c ç  `a à  ^e ê  ~a ã  ~n ñ  \"u ü  (and the capitals)"
    yield "# Any other key after a dead key types both: it's, \"abc\", `code`, ~/."
    yield "# The dead key followed by Space types the symbol alone."
    for dead, (symbol, accents) in DEAD_KEYS.items():
        yield ""
        yield f"# {dead} ({symbol})"
        seconds = {**LETTERS_AND_DIGITS, **PUNCTUATION, **DEAD_AS_SECOND}
        for key, char in seconds.items():
            out = accents.get(key, symbol + char)
            yield f"<{dead}> <{key}> : {quote(out)}"
        yield f"<{dead}> <space> : {quote(symbol)}"


if __name__ == "__main__":
    print("\n".join(lines()))
