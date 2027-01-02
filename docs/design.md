# Deadmark: design

A world PvP bounty board for WoW Forever (interface 16001). By Josh "Kkthnx" Russell.

## Goals

- Post a gold bounty on an enemy player, pledge gold onto someone else's, claim it, prove the kill, record the payment.
- Every player keeps the board themselves, without a server or a website.
- Looks like part of the game: Blizzard's warboard art, frames, tabs and buttons.
- Own libraries.

## Not goals

- Moving gold. The player always presses Send or Trade.
- Unbreakable proof. Any key inside an addon can be read, so nothing here is called secure or signed.
- Retail in this version. Differences between clients stay in `Core/Compat.lua`.
- Live tracking of players without a bounty.

## Constraints

| Fact | Source |
|---|---|
| `COMBAT_LOG_EVENT_UNFILTERED` is closed to addons | API documentation, builds 71619 and 71586 |
| `PARTY_KILL(attackerGUID, targetGUID)` and `UNIT_DIED(unitGUID)` exist, both can be secret | `UnitDocumentation.lua` |
| Addon messages: 255 bytes, cut without an error; no SAY or YELL outdoors | measured in the game |
| A custom channel stops at the hidden realm, whispers cross it | measured in the game |
| Mail between players is delivered by first name only | measured in the game |
| Realm functions return "" and 0 | measured in the game since 71037 |

## Trust

The board is a set of records. Each has one author, and only the author can change it. The server stamps the sender on every message, so:

- What the author sent us themselves is direct. We trust it as the author's word.
- What somebody passed on is relayed. It can carry any name as its author, so it only shows that a contract exists. Kills, claims, pledges, payments, witnesses and disputes count once their author sent them to us; until then the author is asked.
- After a crash other players may remember more of our own records than we do. The player is asked whether to restore it.

A contract's terms cannot change after posting. The reward can only go up. Reputation counts a deal only when payer and hunter both recorded the payment.

- Several players can report the kill until one is paid. The poster picks the hunter by paying. Any payer can doubt a kill; the poster's doubt turns down a kill they have not paid, even a witnessed one, and turning down a second kill of the same hunter turns down the hunter. Reputation shows how often a player did that to witnessed kills.
- The hunter's word alone closes a contract only after the two days for paying are over.
- A pledge or bounty taken back after the kill is still owed.
- A claim lasts two hours and can be renewed for one day at most, to the minute, then an hour's break. Nobody holds more than three.
- A kill against somebody else's claim is on record, but only counts when the poster pays it.
- A kill has to be reported within ten minutes and has to meet the conditions.
- What this cannot stop: two players who work together can make up a kill and a witness. That is why the poster decides.
- A player can be ignored. Their records are dropped and not passed on.

- Hearsay takes nothing from the author it names: no room on the board, no id. It remembers who brought it, one player can bring 150 contracts at most, and ignoring that player clears them.
- Everybody dates their own records, so each client also keeps when a claim or a kill arrived. A claim or a kill with an older date than one we already knew goes behind it, and a claim first heard of after somebody's kill does not cover it.
- A kill that arrives more than ten minutes after its date is shown, so that somebody who was away learns of it. It cannot undo a cancel, and it makes nobody late on that board. Boards that heard it in time say that the poster owes, so a poster who cancelled without knowing of it sees the kill and can pay. No trade is booked on it by itself.
- Hearsay counts for no reputation and cancels nothing. Of a cancel, the sheet then says that somebody says so.
- Only a witness who saw the hunter do it makes a kill "Witnessed". Who only saw the target die is counted apart.
- What somebody passed on earlier gives its author no older place once they confirm it.
- With more than one hunter in the running only the poster's payment closes the contract, and who pledged pays nothing before the poster has picked.
- A pledge made after the kill, raised or not, or on a paid contract, does not count, and gives no right to complain. A board that heard the kill in time goes by what reached it first, not by the date on the pledge. Right after login a cancel has to wait until the board has caught up.
- What was paid and confirmed stays: the hunter cannot take that kill back, nobody can complain about it, and gold added afterwards is not owed. A part payment closes nothing.
- A kill sent again with other circumstances counts as a new report. A pledge taken back is only owed again for a kill that was reported in time. When the poster pays for a kill that misses the conditions or the time, the others owe nothing for it.
- Who pays hears of a kill however late it arrives. For everybody else it has to arrive within a week.
- News that only somebody else passed on makes us ask its author. Anybody can make such news up, so without a part in the contract about three players ask, not all.
- Known limits, because there is no server to ask: many forged records in one player's name make everybody ask that player, who answers only with what they really wrote (players on 0.1.4 still ask for, and send, whole contracts); a board that first hears of a closed deal can show gold added afterwards as unpaid; made-up hearsay can hide the true contract from a newcomer until its author is online; an author who sends two different first texts leaves two boards apart; three players can fill the list of lost records; somebody can cancel in the half minute before a kill is known, and only a witnessed kill then counts against them.
- Boards that heard the same records at other times can judge them otherwise. The word of whoever decides it, or pays for it, settles that: the poster's on the order of the kills, and whether a claim stands in the way of one; the hunter's on whether they knew a pledge before their kill. "Did not know it" is final. A board that heard the kill in time does not believe that a claim it heard of later stands in the way. A late kill still undoes no cancel and makes nobody late, whatever the poster says.
- What can still differ for good: whether a claim stands in the way of a kill, when one board missed the claim and heard the kill in time; and a cancel or a pledge taken back whose message got lost just before a kill. A pledger can also make their debt smaller on the board of a hunter who logged in less than 45 seconds before the kill: an honest message that comes late looks the same.
- Limits: 60 contracts by one author, 3 records of one type in a contract by somebody with no part in it, 8 lost records in one contract. A full board drops the oldest closed contracts of whoever has most.
- Gold in a trade is booked only when no item changed hands; else the player is asked.
- A record that changes all the time is passed on once a minute, and shown as a toast twice in ten minutes at most.
- A cancel or a pledge taken back that arrives after a known kill is late when it is dated more than 30 seconds back, and the reward is still owed.

## Records

| Type | Author | Says |
|---|---|---|
| C | poster | target, reward, expiry, conditions, note, cancelled |
| P | pledger | extra gold they owe themselves |
| L | hunter | claim, 2 hours, renewable |
| K | hunter | kill: time, place, how it was seen |
| W | witness | saw the target die, or saw the hunter do it |
| S | payer | "I paid this hunter" |
| R | hunter | "I got paid by this payer" |
| D | hunter or payer | dispute: unpaid, or a contested kill |

The state is worked out from the records: open, claimed, killed, disputed, paid, cancelled, expired. When two hunters report a kill, the claim holder comes first, then the earlier kill. The poster decides whom to pay.

A kill is "Witnessed" when another player's addon saw the hunter do it, "Recorded" when it comes from the game's own event, and "Hunter's word" when it was reported by hand.

## Looks

A face is class, race, sex, level and guild of a player. It is only shown, and no rule reads it.

- Learnt from the enemies a player targets, points at or sees a nameplate of, in the open world. Shared for wanted players, with the bounty and with sightings; each player also sends their own. A setting ("Share sightings") keeps what the player saw to themselves.
- A player whose board has a wanted name without a face asks for it. Those who know wait a random moment, and the first answer keeps the others quiet. If nothing comes, it asks once more after three minutes, then every half hour.
- Kept only for names on the board. Own eyes beat the player's own word, which beats what others say. Others can add a level or a guild to a face we know, never another class.
- Pictures are flat: the game's portrait of somebody in sight, else the picture of their race, else a question mark. The class is a badge in the corner. The game cannot draw a player who is not there.

## World

- The Grudges page lists who killed the player outdoors, from `PARTY_KILL` or else the death recap. Kept on this computer, at most 50. Only the look is sent, when the player posts a bounty on them and shares sightings. What the game hides is not guessed. A kill by a pet counts for its owner, both ways. The player's own kill of somebody on the list counts as revenge (`evened`), outdoors only.
- When the game records the player's own bounty kill, the addon takes one picture 0.7 seconds later, with the toast on it. It stays on this computer. It helps a poster who asks, but is no proof for the addon: a picture can be faked.
- "Share in chat" writes one line into the chat box, at most 255 bytes, without coins. The player sends it, or not. `[Deadmark: Name #id]` in it becomes a link for everybody with the addon. The name on it comes from the reader's own board, and a click on a bounty they do not have asks the player who wrote the line.
- One player can put 50 gold on a bounty (about an hour of farming at 60). It runs for 12 hours to 3 days, and a player has 5 open at most. In the simulation a new board with 100 shared bounties is full after 2 minutes, with 300 after 17, with 600 not after an hour. So a bounty without a kill is passed on for one day after it ends, a paid one for seven.
- Marks and pins are our own frames, anchored to nameplates and to the canvas of the world map. A nameplate from another addon is known by its frame in `plate.unitFrame` (oUF, Plater) or `plate.TPFrame` (Threat Plates). The mark stands beside those, measured from the health bar of an oUF plate, because names and auras are stacked above it. The game's own pins are not used, because part of their setup is protected in combat.
- The right-click menu gets two lines, added to the game's own menu of an enemy player with `Menu.ModifyMenu`. Somebody who already has a bounty from the player only gets the line that shows it.
- A sighting from somebody else spares ours only when it names the same place, so a false one cannot silence a true one.
- The game says that the player changes the layer, but not which one it is. Sightings from before are dropped, bounties and claims stay. A sighting from somebody else can be from another layer, and the pin says so.

## Approaches considered

1. Records with one author each, merged by revision. This is what we use. Works with players offline, needs no agreement between clients.
2. One shared state per contract, passed around. Smaller, but two players acting at once overwrite each other.
3. A chain of signed records. Looks safer than it is, because the key ships with the addon.

## Network

Routes: hidden custom channel, guild, group, whispers. A new record goes out on all of them, and to people in the contract by whisper. Clients pass on what is new to them, at most three hops, after a random wait, and not if they already heard it again. At login a short digest goes out; whoever differs trades only the missing contracts. Kills, claims, pledges and cancels are judged by when they arrive, so their author sends them again after half a minute and after three. The one person a record is for hears it again after 30 and 180 seconds if they are outside the channel and were heard from in the last day, until the game says they are offline.

A word (op `T`) is no record: it is sent when it changes, with a contract somebody asks for, and to who asks only for the word (op `W`). Older versions ignore both.

Several answer; each contract is fetched from one of them and from the next when nothing comes. Of a contract both have, only the records the other lacks travel (`D`; a `+` in hellos and lists says who understands it). A question that ends in `.` is only about the other's own records. Questions (`G`, `W`), lists and `D` count only by whisper.

## Pictures

- `Art` holds our own pictures as 32 bit TGA, sides a power of two, about twice the size they are drawn at. Files are stretched to fit; `SHAPE` in `UI/Skin.lua` has the real proportions.
- "WANTED", "DEAD" and "PAID" are pictures with English words. A poster falls back to text when "WANTED" is translated; the stamps would need the same.
- New files showed after logging out to the characters and back in (build 71619, 2026-12-29). If one stays green, restart the whole game.
