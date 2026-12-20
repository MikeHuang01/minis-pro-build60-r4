#!/bin/sh
# Recording workload for numpy's _multiarray_umath image.
#
# First run the upstream Minis AOJIT workload (pandas aggregation + PDF/PPT
# document generation + Pillow) when its optional packages are importable
# (py3-pandas py3-matplotlib py3-reportlab py3-pip + python-pptx), then ALWAYS
# run the numpy-only core workload. The image therefore never depends on pip
# or PyPI being reachable: if python-pptx is missing, numpy_core.py still
# exercises ndarray/ufunc/reduction/sort/linalg/fft/random/IO paths broadly.
cd /tmp/aojit/doc 2>/dev/null || { echo "FAIL numpy: no /tmp/aojit/doc"; exit 1; }
if python3 -c 'import pandas, matplotlib, reportlab, pptx, numpy' >/dev/null 2>&1; then
    sh /tmp/aojit/doc/numpy_train.sh || { echo "FAIL numpy: upstream doc workload failed"; exit 1; }
else
    echo "WARN numpy: optional doc packages missing, running numpy-core only"
fi
python3 /tmp/aojit/minis/numpy_core.py || { echo "FAIL numpy: numpy-core workload failed"; exit 1; }
echo numpy-train-ok
