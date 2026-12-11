# Client integrations

## Vibeshift integration guides

- Recognize and open room invites, read encrypted message casts, and join open rooms where the creator has enabled direct joins. [Rooms integration guide](https://vibeshift.onchain.cooking/miniapps/vibeshift/rooms/INTEGRATION.md)
- Read public sticker pack manifests and render image embeds. Draft 0.2 covers the `#sticker=v1` marker Vibeshift emits. [Sticker pack guide](https://vibeshift.onchain.cooking/miniapps/vibeshift/stickers/INTEGRATION.md) · [Draft 0.2](https://vibeshift.onchain.cooking/miniapps/vibeshift/stickers/DRAFT-02.md) · [Live Network Code manifest](https://vibeshift.onchain.cooking/api/vibeshift/sticker-packs/network-code)
- Import and export the shared subset of Quorum and Quilcast themes, with JSON examples for both formats. [Portable themes guide](https://vibeshift.onchain.cooking/miniapps/vibeshift/themes/INTEGRATION.md)

## TabbyCats portable lists

Use caster-list v1 to import account and keyword feeds from Farcaster and Hypersnap clients. [Shared v1 specification](https://github.com/justinquidli/tabbycats/blob/main/docs/caster-list.md)

1. For a TabbyCats share link at `https://tabbycats.party/f/<id>`, fetch the same path with `.json` appended. For other hosts, accept a direct JSON URL or find the `application/caster-list+json` alternate link advertised on the share page. [Tabby Litter share page](https://tabbycats.party/f/AQYdYbKG) · [Live v1 JSON](https://tabbycats.party/f/AQYdYbKG.json)
2. Check for `format: "caster-list"` and `version: 1`. Build the feed from the full FIDs in `accounts` or the query in `words`. Use `network` to select the cast origin when specified, and apply `only` to filter account lists.
3. If you follow updates, use the spec's curator signature and revision checks before accepting a new version. To find lists a curator has chosen to publish on their profile, query the host's `/.well-known/caster-lists?curator=<fid>` endpoint. See the [live TabbyCats response for FID 8004](https://tabbycats.party/.well-known/caster-lists?curator=8004).

Vibeshift's caster-list draft 0.2 proposes a version 2 format with breaking changes to signing. The example and test vectors use version 2. Use v1 for TabbyCats interoperability. [Draft 0.2](https://vibeshift.onchain.cooking/miniapps/vibeshift/caster-lists/DRAFT-02.md) · [Signed example](https://vibeshift.onchain.cooking/miniapps/vibeshift/caster-lists/EXAMPLE.json) · [Test vectors](https://vibeshift.onchain.cooking/miniapps/vibeshift/caster-lists/TEST-VECTORS.json)
