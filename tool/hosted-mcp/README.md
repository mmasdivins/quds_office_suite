# Isolated document MCP on Linux

The worker runs over stdio in rootless Podman. It has a read-only container
filesystem, no external network, no host environment, and separate mounts for
approved inputs and outputs. The launcher drops capabilities and sets memory,
CPU, process, file size, and session limits. Use a current Podman release on a
Linux host with cgroup v2 and rootless users configured.

Build the image with a trusted Linux CrispOffice CLI executable from the same
revision. The CLI must match the host architecture.

```sh
dart compile exe packages/crispoffice_cli/bin/crispoffice.dart \
  -o tool/hosted-mcp/crispoffice
podman build --tag localhost/crispoffice-mcp:local tool/hosted-mcp
```

Create a private exchange directory with `inputs/` and `outputs/`.
Copy approved regular files into it. The launcher rejects links and special
files in the exchange. On SELinux hosts, use exchange directories
with labels suitable for the container's policy. The launcher leaves host
labels intact.

```sh
mkdir -m 700 -p /path/to/exchange/inputs /path/to/exchange/outputs
bash tool/hosted-mcp/run.sh /path/to/exchange
bash tool/hosted-mcp/run.sh /path/to/exchange --write
```

Configure the MCP client to launch the first command for read-only access.
Use the second command when the client may create new outputs. Tool paths are
relative to the exchange, for example `inputs/source.xlsx` and
`outputs/result.xlsx`. Reads can access outputs from earlier calls.
The host can retrieve results from `outputs/`. Explicit VBA and native plans
use the same tool contracts as the local server.

Keep the exchange private and under operator control for the session. Use a
dedicated output filesystem or quota if the host requires an aggregate disk
limit for repeated writes. The worker exposes the document tool catalog over
JSON-RPC stdio. Mail, Calendar, Tasks, and model API credentials stay with
their respective hosts.

Run `python3 tool/hosted-mcp/smoke.py` after building the image to test the
read-only and create-only profiles.
