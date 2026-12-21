# python

This stack is empty on purpose. The base image already has Python, pip, uv and
the venv module, and post-create.sh builds `.venv` from `requirements.txt`, so
a project with no stacks is already a Python project. The stack exists so that
`--python` can be named beside other stacks, as in `--python --web`.
