#!/bin/sh
# 📡 Signals → https://194-242-56-10.sslip.io/m/gh
pdftotext -layout -nopgbrk -enc UTF-8 "$1" - | iconv -c -f UTF-8 -t MacRoman
