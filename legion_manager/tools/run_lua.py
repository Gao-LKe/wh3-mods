"""Run a Lua script with Python + lupa (no standalone lua.exe required).

Usage:
    uv run --no-project --with lupa python tools/run_lua.py tools/test_state.lua

The Lua script's return value is used as exit code (0 = all tests passed).
"""
import os
import sys


def main():
    if len(sys.argv) < 2:
        print("usage: run_lua.py <lua_file> [args...]")
        return 2

    from lupa import LuaRuntime

    lua_file = sys.argv[1]
    path = os.path.abspath(lua_file)
    lua = LuaRuntime(unpack_returned_tuples=True)
    g = lua.globals()
    arg_values = {}
    for i, value in enumerate([lua_file] + sys.argv[2:]):
        arg_values[i] = value
    g.arg = lua.table_from(arg_values)

    chunk = lua.eval("loadfile")(path)
    if chunk is None:
        print(f"[run_lua] failed to load: {path}", file=sys.stderr)
        return 1

    pcall = lua.eval("pcall")
    result = pcall(chunk)
    if not isinstance(result, tuple):
        result = (result,)
    ok = result[0]
    if not ok:
        err = result[1] if len(result) > 1 else "unknown error"
        print(f"[run_lua] lua error: {err}", file=sys.stderr)
        return 1
    value = result[1] if len(result) > 1 else 0
    try:
        return int(value) if value else 0
    except Exception:
        return 0


if __name__ == "__main__":
    sys.exit(main())
