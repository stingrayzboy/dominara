# Backup script changes

Read the [backup module guide](../modules/backup/AGENTS.md) before touching snapshots, restore paths, health stamps or saved credentials. Treat database dumps and host configuration as part of recovery. Keep the latest attempt distinct from the last successful verification.

Use synthetic data and a disposable Linux environment for restore testing. Choose test areas from the module guide according to the script changed.
