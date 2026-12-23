# Data files

Glance downloads these files from the `main` branch once a day, so a change here reaches everyone without publishing a new version. The app also carries a copy from when it was built.

## prices.json

[Anthropic API prices](https://platform.claude.com/docs/en/about-claude/pricing) in US dollars per million tokens, used for the estimated cost in Statistics.

- `updated`: the day the prices were checked, as `YYYY-MM-DD`. Change it with every edit: between the downloaded file and the one inside the app, Glance uses the most recent.
- `models`: one entry per model version, without the date some model names end with. A version that isn't listed shows no cost.
- `input`, `output`, `cacheRead`: the list prices. Cache writes aren't listed because they are always 1.25× the input price (5 minutes) or 2× (1 hour).
- `longPrompt` (optional): requests with more than `over` input tokens, cache included, cost `multiplier` times more.

If anything in the file is wrong, Glance ignores all of it and keeps the prices it had. The tests check it with every push.
