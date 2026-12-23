"""Verify the hosted MCP profile over its normal stdio entry point."""

import json
from pathlib import Path
import subprocess
import tempfile


def request(number, method, params):
    return {"jsonrpc": "2.0", "id": number, "method": method, "params": params}


def invoke(command):
    messages = [
        request(1, "initialize", {
            "protocolVersion": "2025-11-25",
            "capabilities": {},
            "clientInfo": {"name": "hosted-smoke", "version": "1"},
        }),
        {"jsonrpc": "2.0", "method": "notifications/initialized"},
        request(2, "tools/list", {}),
        request(3, "tools/call", {
            "name": "office_create",
            "arguments": {"output": "inputs/forbidden.xlsx", "rows": "No"},
        }),
        request(4, "tools/call", {
            "name": "office_create",
            "arguments": {"output": "outputs/report.xlsx", "rows": "Amount\n42"},
        }),
        request(5, "tools/call", {
            "name": "office_create",
            "arguments": {"output": "outputs/report.xlsx", "rows": "Overwrite"},
        }),
    ]
    response = subprocess.run(
        command,
        input="".join(json.dumps(message) + "\n" for message in messages),
        capture_output=True, text=True, timeout=90,
    )
    if response.returncode:
        raise RuntimeError(response.stderr)
    return {entry["id"]: entry for entry in map(json.loads, response.stdout.splitlines())}


def main():
    launcher = Path(__file__).with_name("run.sh").resolve()
    with tempfile.TemporaryDirectory(prefix="crispoffice-hosted-") as directory:
        exchange = Path(directory)
        (exchange / "inputs").mkdir()
        (exchange / "outputs").mkdir()
        command = ["bash", launcher, exchange]
        readonly = invoke(command)
        names = {tool["name"] for tool in readonly[2]["result"]["tools"]}
        assert "office_create" not in names and "office_zotero" not in names
        assert readonly[4]["result"]["isError"]
        create = invoke([*command, "--write"])
        names = {tool["name"] for tool in create[2]["result"]["tools"]}
        assert "office_create" in names and "office_cite" not in names
        assert create[3]["result"]["structuredContent"]["error"]["code"] == "path_outside_root"
        assert not create[4]["result"]["isError"]
        assert create[5]["result"]["structuredContent"]["error"]["code"] == "output_exists"
        assert list((exchange / "inputs").iterdir()) == []
        assert (exchange / "outputs" / "report.xlsx").is_file()


if __name__ == "__main__":
    main()
