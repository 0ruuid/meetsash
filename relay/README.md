# Feedback relay

The feedback forms in the app and on the website post here, and this posts to a Discord channel. It exists because a Discord webhook address is a password: anyone who has it can post to the channel or delete the webhook. Sash is open source, so the address must not be in the app or the website.

It is one small function for [Vercel](https://vercel.com), with no dependencies. It keeps nothing.

## Set it up

1. In Discord, open the channel's settings, then **Integrations > Webhooks > New Webhook**, and copy its URL.
2. In Vercel, import this repository as a new project. Set **Root Directory** to `relay` and **Framework Preset** to Other.
3. Add an environment variable called `DISCORD_FEEDBACK_WEBHOOK` and paste the URL. To be tagged on each message, add `DISCORD_FEEDBACK_USER_ID` with your Discord user ID. Then deploy. [.env.example](.env.example) lists every setting.
4. Put the public address in `relay/ADDRESS`, for example `https://your-project.vercel.app/api/feedback`. The app and the website both read that file when they are built. While it is empty, their feedback buttons open GitHub issues.

If the website runs anywhere other than `proxyy587.github.io`, add its origin to `ALLOWED_ORIGINS`, separated by commas.

If people send junk, add a rate limiting rule for `/api/feedback` under **Firewall** in Vercel. The function has a limit of its own, but each running copy counts separately. If the webhook ever leaks, delete it in Discord and make a new one.

## Try it

```sh
node --env-file=.env dev.js     # posts to the real channel, with the two settings above in relay/.env, which git ignores
node dev.js     # runs it on this Mac with a pretend Discord that prints each message
node --test     # tests
```

`SASH_FEEDBACK_URL=http://localhost:4180/api/feedback .build/debug/Sash` points a debug build at it, and `FEEDBACK_URL` does the same for the website.
