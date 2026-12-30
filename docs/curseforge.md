Name: Deadmark: Bounty Board
Summary: Post a gold bounty on an enemy player in WoW Forever. Hunters claim it, the kill is recorded, and everyone sees who pays. Wanted posters, map sightings, nameplate marks and a revenge list for world PvP.

---

Deadmark is a bounty board for world PvP on WoW Forever. Put a price on an enemy player, and anyone on your side who has the addon can claim the hunt, get the kill and collect the gold from you.

![The board with six wanted posters. The sheet on the right shows the reward, the note, who posted it and where the target was last seen.](https://raw.githubusercontent.com/Kkthnx-Wow/Deadmark/main/docs/screenshots/board.jpg)

Open it with `/deadmark`, the minimap button, or a key you set in the game's key bindings.

This is 0.1.5, a test version. It has been played with two clients so far, so expect rough edges and please report them. The bounties in these pictures are samples.

## Posting a bounty

Right-click an enemy's target frame and choose "Post a bounty". The form opens with their name in it. You can also type `/deadmark post`, or click "Post a bounty" on the board and pick somebody who killed you or whom you met since you logged in. Set the reward (up to 50 gold), how long it runs (12 hours to 3 days) and, if you like, a note. You can ask for a kill in the open world only, or for a hunter who works alone.

The gold stays in your bags. A bounty is a promise to pay within two days of the kill, and everybody sees whether you kept it. Other players can pledge up to 50 gold each on top of yours, and each of them pays their own part.

"Share in chat" writes the bounty into your chat box. Players with Deadmark see a link there: they can hover it for the terms, or click it and the board opens on that bounty. Everybody else reads a normal line. Shift-click a bounty on the board while you type to link it, the way you link an item.

## Hunting

Claim a bounty and the hunt is yours for two hours. You can renew it for up to a day, and hold three hunts at once.

![A claimed hunt. The sheet shows who the hunter is and how long the claim lasts.](https://raw.githubusercontent.com/Kkthnx-Wow/Deadmark/main/docs/screenshots/hunt.jpg)

A wanted player has a skull and the reward at their nameplate, and the reward in their tooltip. The mark sits above the game's own nameplates. With Plater, Threat Plates or an interface built on oUF, it sits to the right. You can change the side and the distance in the options. When somebody with Deadmark sees them in the open world, the place shows up on your world map for a quarter of an hour.

![A skull and the reward above a wanted player's nameplate.](https://raw.githubusercontent.com/Kkthnx-Wow/Deadmark/main/docs/screenshots/nameplate.jpg)

![The world map of Stranglethorn Vale with four wanted players pinned on it.](https://raw.githubusercontent.com/Kkthnx-Wow/Deadmark/main/docs/screenshots/map.jpg)

Get the kill and the game's own kill event records it. If another player with the addon saw you do it, the kill is marked as witnessed. Deadmark also takes a screenshot with the alert and its kill code on it. The picture stays in your Screenshots folder and is never sent, so it's yours to show if a poster asks.

![Two alerts after a kill: one for the revenge, one for the reward with the kill code.](https://raw.githubusercontent.com/Kkthnx-Wow/Deadmark/main/docs/screenshots/alerts.jpg)

## Getting paid

Pay by trade or by mail. With a trade, put the gold in and accept, and the contract turns to "Paid" for both of you. For mail, open the Send Mail page and click "Fill in mail": the name, a subject with the kill code, a short letter and the gold are filled in, and you press Send yourself.

The game delivers mail by first name only. If two players share a first name, the gold can reach the wrong one, so a trade is safer.

<img src="https://raw.githubusercontent.com/Kkthnx-Wow/Deadmark/main/docs/screenshots/paid.jpg" width="420" alt="A contract stamped PAID, with who killed the target, where, the proof and the payment.">

The Reputation page adds up who pays, who pays late and who gets the kills. Any contract with a kill has a receipt you can copy into Discord or a forum.

## Grudges

Enemies who kill you outdoors go on a list with the place and the score between you. From there you can put a bounty on them. Only you see the list. If you post a bounty on one of them, their class, race, level and guild go with it, unless you turned off sharing.

![The Grudges page with two enemies and the kills on both sides.](https://raw.githubusercontent.com/Kkthnx-Wow/Deadmark/main/docs/screenshots/grudges.jpg)

## Limits

There is no server behind Deadmark. The boards of its players talk to each other through a hidden chat channel, your guild, your group and whispers, so:

- You only see bounties from your own faction, and mostly from your own realm. Guild and group members can carry them to other realms.
- No addon can hold or send gold, so a poster can refuse to pay. Their record will show it.
- Two players who work together can make up a kill, so the poster has the last word. Turning down a witnessed kill stays on the poster's record.
- Sightings carry your name. You can stop sharing them in the options.

It runs on WoW Forever only (interface 16001) and is in English. Not tried in the game yet: the right-click menu, nameplates from other addons, the board on a Horde character, payment by trade, a third player as witness, and the board in combat.

## Installing

Put the `Deadmark` folder into `World of Warcraft\_forever_\Interface\AddOns`, so that you get `AddOns\Deadmark\Deadmark.toc`, and restart the game.

## Commands

| Command | What it does |
|---|---|
| `/deadmark` or `/dmark` | Opens or closes the board |
| `/deadmark post [name]` | Opens the form for a bounty, with your target's name if you give none |
| `/deadmark ignore [name]` | Keeps a player off your board, or lists those you ignore |
| `/deadmark unignore name` | Lets them back |
| `/deadmark options` | Opens the options: alerts, sounds, map pins, nameplates, kill screenshots |
| `/deadmark status` | Shows the version, players heard and messages sent |

## Reporting a bug

Open an [issue](https://github.com/Kkthnx-Wow/Deadmark/issues) with what you did just before, a screenshot and the error text. `/console scriptErrors 1` makes the game show errors. You can also ask on [Discord](https://discord.gg/Rc9wcK9cAB).

## License

Written by Josh "Kkthnx" Russell. All Rights Reserved: you can use Deadmark and change your own copy, but not share or reuse it without permission.
