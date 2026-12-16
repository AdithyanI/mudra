# Security

Mudra watches your camera and can press keys and run commands, so security reports matter.

## Reporting a vulnerability

Please report it privately through GitHub: open the [Security tab](https://github.com/AdithyanI/mudra/security) and choose **Report a vulnerability**. Do not open a public issue for it.

I will answer within a few days and say what happens next.

## Supported versions

Only the latest release gets fixes. Mudra updates itself, so a fix reaches installed copies with the next release.

## What Mudra does and doesn't do

- Camera frames are analysed in memory with Apple's Vision framework and are never stored or sent.
- The only network request is a daily check of `https://mudra-updates.adithyan.io/latest.json`, which can be switched off. An update is installed only if it is signed by the same Apple developer and matches the published SHA-256.
- Releases are signed with a Developer ID and notarized by Apple.
