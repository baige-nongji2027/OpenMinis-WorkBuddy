#!/bin/sh
# [T-ci-diagnostics] A probe for the annotation path: runs on the same
# step shape the build uses, so the run page shows whether an annotation
# written after a failing command is visible at all.
echo 'probe: start'
echo 'probe: simulated failure below'
exit 1
