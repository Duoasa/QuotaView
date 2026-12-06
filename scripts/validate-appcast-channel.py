#!/usr/bin/env python3
"""Check every Sparkle asset belongs to the selected macOS release channel."""
import argparse
import re
import xml.etree.ElementTree as ET

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("channel", choices=("open-source", "official"))
parser.add_argument("feed")
args = parser.parse_args()
prefix = "macos-official-" if args.channel == "official" else ""
version = r"v[0-9]+\.[0-9]+\.[0-9]+"
build = r"-build\.[0-9]+"
tag = prefix + version + (build if prefix else f"(?:{build})?")
base = re.escape("https://github.com/Duoasa/QuotaView/releases/download/")
asset = re.compile(base + rf"(?P<tag>{tag})/QuotaView-(?P=tag)\.zip")
rss = ET.parse(args.feed).getroot()
channels = rss.findall("channel")
if rss.tag != "rss" or len(channels) != 1:
    parser.exit(1, "Expected one RSS channel.\n")
for item in channels[0].findall("item"):
    enclosures = item.findall(".//enclosure")
    if len(enclosures) != 1 or not asset.fullmatch(enclosures[0].get("url", "")):
        parser.exit(1, f"Unexpected installer in the {args.channel} feed.\n")
