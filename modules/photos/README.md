# Upload phone photos with Immich

Choose **Back up my family's photos**, or run `dominara add photos`. Run `dominara next` for the Immich address (normally port 2283). Open it, select **Getting started** and create the administrator account. In the Immich phone app, sign in at the same address and turn on backup. Keep the app on your home Wi-Fi during the first large upload.

Verify that one upload appears in the web app and can be downloaded as an original. Keep the photos and Immich database together in recovery backups. Use the [Immich commands](../../docs/MODULE_COMMANDS.md#photos) to inspect upload processing, jobs and external-library scans.

On a host with Intel graphics, optional Quick Sync and OpenVINO acceleration can reduce CPU load during video transcoding and search or face jobs. It does not move every upload task off the CPU. Review the [Immich acceleration setup](../../docs/HARDWARE_ACCELERATION.md#5-immich-intel-video-and-machine-learning-acceleration) before enabling it; installation leaves this option off unless you configure it separately.
