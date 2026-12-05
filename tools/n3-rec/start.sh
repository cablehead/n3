#!/bin/sh
# Starts a take into the folder $1: N3Rec.app, opened by macOS rather than
# run as a child, so the permissions it asks for are its own.
exec open -n "$(dirname "$0")/../../bin/N3Rec.app" --stdout "$1/log" --stderr "$1/log" --args "$1"
