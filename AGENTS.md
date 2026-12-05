# Contributing to Privacy Dots

- Start with what the user should see in active, idle, unavailable, and outside-session states. Never imply that a missing or failed sensor sample proves a device is idle.
- Keep monitoring unprivileged and local. Avoid collecting more metadata than the feature needs. Treat device names, window titles, helper output, and history files as untrusted; keep them plain text and out of shell strings.
- Use synthetic device and history fixtures. Test normal use, malformed input, and helper failure or restart; for storage changes, test older state and clear-history behavior. Run the Python and JavaScript tests from the README and validate the plugin manifest.
- Use synthetic data for previews. Follow the [Marketplace submission guide](https://github.com/omacom/omarchy-plugin-marketplace/blob/main/SUBMISSION.md) and review the exact release commit. Keep installation, removal, dependencies, and privacy limitations current in the README.
