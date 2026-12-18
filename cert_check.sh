#!/bin/bash
# 📡 Signals → https://194-242-56-10.sslip.io/m/gh

domain=$1

openssl s_client -connect $domain:443 -servername $domain
