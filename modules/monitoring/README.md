# See server health in Grafana

Choose **Charts and logs of how my server is doing**, or run `dominara add monitoring`. Use `dominara next` to find Grafana (normally port 3000) and sign in as `admin` with the password from setup. Open **Dashboards** for the provisioned Performance and Logs views.

Use `dominara exec monitoring check` and `dominara exec monitoring targets` if a dashboard stops updating. SMART disk metrics are optional and may be absent. See the [monitoring commands](../../docs/MODULE_COMMANDS.md#monitoring) for checks and retention, and the [monitoring configuration](../../monitoring/README.md) for dashboards and collectors.
