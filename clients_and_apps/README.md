# Hypersnap Clients and Apps

This is a list of hypersnap-compatible clients and applications.

For implementation guides and a live portable list example, see [Client integrations](../client_integrations/).

**Note that this list does not vouch for the security of any project: due diligence projects and developers yourself before trusting any with your keys!** ☝️😺

## Index

- [Clients](#clients)
  - [GenyCaster](#genycaster)
  - [HomieHouse](#homiehouse)
  - [Juke](#juke)
  - [Linkcast](#linkcast)
  - [meowdy](#meowdy)
  - [Opencaster](#opencaster)
  - [Quilcast](#quilcast)
  - [Quorum](#quorum)
  - [Renegade](#renegade)
  - [TabbyCats](#tabbycats)
  - [Terminus](#terminus)
  - [Vibeshift](#vibeshift)
- [Applications](#applications)
  - [Forkcaster 🍴](#forkcaster-)
  - [snapdiff](#snapdiff)
- [Other Neat Stuff](#other-neat-stuff)
  - [Charge Sheet](#charge-sheet)
- [Add Your Project](#add-your-project)

## Clients

### GenyCaster

<a href="https://github.com/user-attachments/assets/359f9f22-971d-4b10-9778-91266195e88f" target="_blank">
  <img src="https://github.com/user-attachments/assets/359f9f22-971d-4b10-9778-91266195e88f"
       alt="GenyCaster screenshot"
       width="400">
</a>

- Description: GenyCaster is a high-performance, local-first Farcaster client with a cross-platform, multi-node architecture built for the next generation of social experiences.
- Developer: [GenyLeap](https://genyleap.com)
- Link(s): [website](https://genycaster.xyz)
- Pure hypersnap? ✅ (By default, with support for multiple nodes and protocols.)

### HomieHouse
- Description: A client and learning hub powered by Hypersnap, with cast-based learning lessons.
- Developer: [auntiehomie](https://github.com/auntiehomie)
- Link(s): [website](https://homiehouse.app) | [source](https://github.com/auntiehomie/homiehouse)
- Pure hypersnap? ✅ (Core social reads, writes, and signer authorization use Hypersnap. Operators can configure a personal node with Haatz as a fallback. AI and web search use separate providers.)

### Juke

<a href="https://juke.audio/screenshot.PNG" target="_blank">
  <img src="https://juke.audio/screenshot.PNG"
       alt="Juke screenshot"
       width="400">
</a>

- Description: a Farcaster client for iOS, Android and web built around live audio spaces. Host or join rooms while browsing your feed, casting and reacting, plus voice notes and mini apps.
- Developer: [nickysap](https://farcaster.xyz/nickysap)
- Link(s): [website](https://juke.audio) | [source](https://github.com/99darwin/farcaster-audio)
- Pure hypersnap? no (feeds, profiles, threads, notifications, reactions, follows and all writes go to Juke's own self-hosted Hypersnap node. Outside Hypersnap: mini-app search uses Neynar until Hypersnap supports it, Farcaster Spaces interop and Direct Casts use farcaster.xyz's client API, audio runs on LiveKit, and media uploads go to Cloudinary/S3.)

### Linkcast

<a href="https://linkcast.xyz/screenshots/linkcast.png" target="_blank">
  <img src="https://linkcast.xyz/screenshots/linkcast.png"
       alt="Linkcast screenshot"
       width="400">
</a>

- Description: Discover links on Farcaster.
- Developer: [ghostlinkz.eth](https://warpcats.com/ghostlinkz.eth)
- Link(s): [website](https://linkcast.xyz) | [social](https://warpcats.com/linkcast)
- Pure hypersnap? No (Hypersnap is the main source: casts, profiles, follows, reactions, threads and the webhook come from a Hypersnap node, haatz.quilibrium.com. Linkcast also reads Snapchain every 5 minutes, through Farcaster's public node snap.farcaster.xyz, to pick up casts and Farcaster Articles that never reach Hypersnap, along with the profiles of users who are only on Snapchain.)

### meowdy

<a href="https://qstorage.quilibrium.com/arfonzo/meowdy_screensho_-_hypersnap_purist.png" target="_blank">
  <img src="https://qstorage.quilibrium.com/arfonzo/meowdy_screenshot_-_hypersnap_purist_400w.jpg"
       alt="meowdy screenshot"
       width="400">
</a>

- Description: a CLI and TUI hypersnap client for terminals, scripting, agents and more.
- Status: unreleased
- Developer: [arfonzo](https://warpcats.com/arfonzo)
- Link(s): [demo video](https://x.com/arfonzo/status/2112353529180365281)
- Pure hypersnap? ✅

### Opencaster
- Description: An independent browser client forked from Quorum Desktop, with public browsing and browser-held device signing keys. Client and gateway code are AGPL-3.0; the optional WalletConnect SDK uses a non-OSI Community License.
- Developer: [Arca Computer](https://arca.computer)
- Link(s): [website](https://opencaster.org) | [source and self-hosting](https://github.com/arcacomputer/opencaster/tree/main/hypersnap)
- Pure hypersnap? ✅ (Social reads/writes and signer authorization use Hypersnap, not Neynar or Farcaster-hosted APIs/login. Opencaster uses its own access-restricted Hypersnap node as primary, with `haatz.quilibrium.com` as fallback. The hosted gateway and media use Cloudflare; optional WalletConnect uses Reown's relay.)

### Quilcast

<a href="images/quilcast.jpg" target="_blank">
  <img src="images/quilcast_400w.jpg"
       alt="Quilcast screenshot"
       width="400">
</a>

- Description: a fast, open-source Farcaster web client that talks to Hypersnap straight from the browser. Feeds, threads, notifications, posting, permissionless signup, multiple accounts, mini apps and MySpace-style profile looks.
- Developer: [borodutch](https://quilcast.com/u/borodutch)
- Link(s): [website](https://quilcast.com) | [source](https://github.com/backmeupplz/quilcast) | [social](https://quilcast.com/u/quilcast)
- Pure hypersnap? no (every read and post goes to a Hypersnap node, haatz.quilibrium.com. Outside Hypersnap: signup registers the FID on Optimism and claims an fname from Farcaster's fname server, image/video uploads go to Farcaster's CDN, and Messages use farcaster.xyz direct casts.)

### Quorum
- Description: official client from quilibrium. Privacy-focused application and website.
- Developer: [Quilibrium](https://github.com/QuilibriumNetwork/)
- Link(s): [website](https://www.quorummessenger.com/)
- Pure hypersnap? ✅

### Renegade
- Description: an independent, installable web client that reads and writes Hypersnap straight from the browser. Lanes for Home, Trending, channels and searches that work signed out, threads and Markdown articles, scheduled posts, stickers, emoji reactions, themes and Quilcast profile looks.
- Developer: [geesmike](https://warpcats.com/geesmike)
- Link(s): [website](https://www.hyperenegade.xyz)
- Pure hypersnap? ✅ (Reads and writes go to Hypersnap nodes: hypersnap.imgnai.com by default, haatz.quilibrium.com as backup, or any node set in Settings. Sign-in adds a browser-held key with gasless self-signed messages from your wallet or recovery phrase, or creates a native Hypersnap account; no Neynar or Farcaster API. Outside Hypersnap: media uploads go to public Blossom servers, channel images come from Farcaster's public channel API until engine V24, link previews and a submit relay run on Renegade's own server, WalletConnect uses Reown's relay, and the optional spam labels and profile looks come from Quilcast.)

### TabbyCats

<a href="images/tabbycats.jpg" target="_blank">
  <img src="images/tabbycats_400w.jpg"
       alt="TabbyCats screenshot"
       width="400">
</a>

- Description: an open-source, Trello-style web client for Farcaster and Hypersnap. Line up feeds side by side as columns: the live firehose, Following, channels and your own lists of accounts, each showing both networks, Farcaster only or Hypersnap only. Share any list as a link, mute accounts across every column, and cast, reply, like and recast.
- Developer: [tabbycats](https://warpcats.com/tabbycats)
- Link(s): [website](https://tabbycats.party) | [source](https://github.com/justinquidli/tabbycats)
- Pure hypersnap? no, by design (it's a client for both networks. Hypersnap reads and writes go straight from the browser to a public Hypersnap node, haatz.quilibrium.com, falling back to hypersnap.rainonmeproductions.com if it's down; either can be picked in About. Hypersnap sign-in uses your recovery phrase once, in the browser, to add a 90-day browser-held key; works for native accounts too. No Neynar. Outside Hypersnap: Farcaster feeds read Farcaster's public Snapchain node, snap.farcaster.xyz, which also tells which app wrote a cast for the per-network filters; Farcaster sign-in uses farcaster.xyz's signer API, and Farcaster posts go through a relay on TabbyCats' own Cloudflare Worker; the channel directory comes from Farcaster's public channel API; shared-feed short links are stored on that Worker.)

### Terminus
- Description: A lightweight, native iOS client for Hypersnap. Feeds, threads, channels, notifications and posting, with your keys kept on your iPhone.
- Developer: [kyb](https://warpcats.com/kyb)
- Link(s): [TestFlight](https://testflight.apple.com/join/cSPBnkud)
- Pure hypersnap? ✅ (Every read and post goes to Hypersnap nodes, and sign-in adds a Hypersnap-only signer. Two read-only lookups go to Farcaster's public API through Terminus's proxy: the channel directory (names and images) and accounts' opt-in status.)

### Vibeshift
- Description: An installable Farcaster web client with customizable feeds for friends, channels, starter packs, and signer apps. Includes signer-app labels and filters, Network School vote/burn badges, Farcaster Stats integration, bulk follow/unfollow tools, threaded conversations, miniapps, tipping, notifications, and themes. Bring your own QStorage or Pinata credentials for image uploads.
- Developer: [mvr](https://vibeshift.onchain.cooking/p/mvr)
- Link(s): [website](https://vibeshift.onchain.cooking) | [social](https://warpcats.com/vibeshift)
- Pure hypersnap? ✅ (Core social reads and writes use our own Hypersnap node through an indexed backend. Some metadata and authentication flows still use Farcaster services; wallets, storage, and tipping are separate integrations.)

## Applications

### Forkcaster 🍴

<a href="https://forkcaster.xyz/landing-dark.png" target="_blank">
  <img src="https://forkcaster.xyz/landing-dark-400.png"
       alt="screenshot"
       width="400">
</a>

- Description: drop-in replacement for any farcaster or warpcast URL, letting users decide which client to use
- Developer: [decent-artlu](https://forkcaster.xyz/decent-artlu)
- Link(s): [forkcaster](https://forkcaster.xyz) | [warpcats](https://warpcats.com) | [/transparency](https://forkcaster.xyz/transparency)
- Pure hypersnap? **no**, attempts to simulate flagship Farcaster experience

### snapdiff
- Description: a read-only comparator that watches Hypersnap and Snapchain nodes side by side. Per-FID cast presence, which node or whole network is missing a cast, shard stalls, and client health, on a public dashboard with a JSON API. Add your own node by URL. Nothing is written and no keys are held.
- Developer: [schmidtiest](https://warpcats.com/schmidtiest.eth)
- Link(s): [dashboard](https://snapdiff.schmidtiest.xyz) | [source](https://github.com/schmrdty/snapdiff) | [telegram bot](https://t.me/snapdiff_bot)
- Pure hypersnap? no, by design (it compares the two networks, so it reads Hypersnap nodes and one Snapchain node. Reads only: no Neynar or Farcaster API, no signer, no writes. The Snapchain side uses Merkle's public node, with a hosted fallback only if that node refuses.)

## Other Neat Stuff

### Charge Sheet
- Description: a running count of Balajis's public statements, graded against his own Network Code rules.
- Developer: [geesmike](http://warpcats.com/geesmike)
- Link(s): [Charge Sheet](https://charge-sheet-two.vercel.app/)

## Add Your Project
If you'd like your project to be added, please get in touch or submit a PR for review. Follow the alphabetical sort. 3 links maximum.

Template example, with screenshot:
```
### Project Name

<a href="https://link.to/image.jpg" target="_blank">
  <img src="https://link.to/image.jpg"
       alt="screenshot"
       width="400">
</a>

- Description: a short description.
- Developer: [dev_name](https://warpcats.com/arfonzo)
- Link(s): [website](https://www.quorummessenger.com/)
- Pure hypersnap? ✅/no (and add details if you want)
```

Template example, no screenshot:
```
### Project Name
- Description: a short description.
- Developer: [dev_name](https://warpcats.com/arfonzo)
- Link(s): [website](https://www.quorummessenger.com/)
- Pure hypersnap? ✅/no (and add details if you want)
```

- **Screenshot:** feel free to include one screenshot, max width 400 pixels. If not, remove the entire `<a>` block from your submission.
- **Pure hypersnap?** relevant for clients and apps to show where the featureset uses hypersnap in lieu of snapchain nodes/neynar API/farcaster API: read/write operations (casts, profile, account management), communications, etc.. For example, if your client uses farcaster's API for certain features like direct messages, it should be detailed here for clarity.
