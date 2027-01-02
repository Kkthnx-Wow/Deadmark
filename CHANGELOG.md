# Changelog

## 0.1.6

This version fixes kills and payments that didn't reach the other player, and hunters with the same first name.

### Hunting

- If you claim a bounty in a group and split up, your kill still reaches the poster. Before, one lost message could leave them on "Claimed".
- A witness goes by the full name. Before, a witness of Hunt Red's kill could vouch for Hunt Blue.
- Kills by your totems and other helpers count while they're still on screen.
- A claim ends after exactly one day of renewing. Before, the last renewal could run two hours longer.

### Paying and getting paid

- After you close the mailbox, gold from somewhere else isn't taken for the payment in a letter.
- "Fill in mail" from an older kill no longer marks a new kill by the same hunter as paid. You get a warning.
- A trade goes to a bounty you still owe, not to one the hunter already confirmed.
- When both sides put gold into a trade, or two payers share a first name, Deadmark asks you.
- A letter that comes back doesn't undo a payment by trade, or one for a later kill.

### Sightings

- Pins and alerts from other players say that the target may be on another layer. Pins also say who saw them or passed it on.
- When you change the layer, old sightings are cleared. Your bounties and claims stay.
- Turning off "Share sightings" also stops what was still waiting to be sent.

### The window

- The bounty form keeps your gold, note and ticks while you look at another bounty, unless you target another enemy meanwhile. Tab moves between its boxes.
- The form says when you already have a bounty on that player, or promise more gold than you carry.
- What waits for you is at the top of your list: kills to decide on, then gold you owe, then gold you're owed.
- When somebody reports a kill on your bounty, the tracker shows it.
- A kill somebody else reported shows its place, time and kill code.
- Cancelling a bounty warns you when another player has news about it that you don't have yet.
- Ignoring a player tells you first if there is gold to be paid between you.
- A click on a list no longer gets lost when the list updates.
- Names typed in small letters get their capitals.

### Boards

- New players get the last records of a large board. Before, a few could be missing.
- After the hidden channel was lost and joined again, your board says hello, so you catch up sooner.
- `/deadmark status` says what is wrong when messages don't get out.
- Deaths are no longer counted twice on the Grudges page after a fall or a reload.

## 0.1.5

Please update if you use 0.1.1 to 0.1.4. In those versions the Grudges and History pages stop with a Lua error as soon as they have an entry.

### Paying and getting paid

- When you trade a hunter the exact amount of one of two bounties, that one is marked as paid. One trade for both also books the certain one when two hunters are in the running for the other.
- If you cancel a bounty before you hear that somebody already made the kill, you can still pay for it. Before, others saw you as late and you had no button to pay.
- You're told to pay your pledge once the poster has picked the hunter, not earlier.
- Gold you pledged after a kill isn't owed for that kill, even if you raised it later. You also owe nothing when the poster pays for a kill that misses the bounty's conditions.
- "Fill in mail" is gone once the hunter has confirmed your payment, so nobody pays twice.
- After a poster turned a kill down, you can pledge a smaller amount again.

### Hunting

- If you killed the target under somebody else's claim, your next kill counts once that claim is over. Before, it was ignored.
- A poster can turn down kills by two different hunters. Before, the second one had no button.
- A contract's page and your list say when the poster turned your kill down or still has to decide on it.
- You can't hunt a bounty on yourself or add gold to it. You also can't add gold once you reported a kill, because that gold never counted.

### Closed loopholes

- Gold added with an old date on it doesn't open a paid deal again.
- Paying for an old made-up kill doesn't bring back gold you took off the bounty.
- A poster can't cancel after an honest kill, or get more time to pay, by having a friend report another one later.
- One made-up message can't make every player send their whole board.

### Names

- The form and `/deadmark ignore` ask for the full name. A first name alone matched nobody.
- Names typed with a small accented first letter find the player.
- Your new guild shows up on other boards right away.

### Boards

- Boards agree more often on who made the kill first and what is owed, also when somebody was offline at the time.
- With nothing going on, the addon sends about a third of the messages it used to. New players usually get the whole board sooner.
- When the hidden channel is full, guild, group and whisper messages still go out.
- When others say that a bounty was cancelled, its page shows that.
- After a crash, "Restore" brings back the kill and the payments of your bounty within two minutes. It used to take about eleven.
- Records that one of your characters lost aren't offered to your other characters.
- A damaged record in the saved file doesn't stop the addon from loading, and a large board doesn't cause a stutter after you log in.

## 0.1.4

- Right-click an enemy's target or focus frame to post a bounty on them. If they already have one, you can open it from there.
- The nameplate mark no longer covers names and auras on interfaces built on oUF, such as KkthnxUI and ElvUI, or on Plater and Threat Plates. It sits to the right of their plates.
- Two new options set the side of the nameplate and the distance from it.
- The mark now also shows when the game learns the name after the nameplate.
- Logging in to a guild with many Deadmark players causes fewer messages.
- When more than ten wanted players have no picture yet, all of them are asked for.
- A kill that was paid and confirmed can no longer be erased or complained about, and adding gold afterwards doesn't open the deal again.
- A hunter can't slip in a hidden kill early to take first place, or to get out of a pledge.
- An old made-up kill no longer brings back gold you took off a bounty.
- Made-up reports in a witness's name no longer keep out the real one, and made-up pledges no longer keep out real ones.
- Posting dozens of empty bounties no longer clears a bad record.
- If you were away for more than a week, you now see the kills you still have to pay for.
- Several texts now say what really happens. Posting a bounty on somebody from your grudge list shares their class, race, level and guild if you share sightings; the page said nothing was sent.

## 0.1.3

- Nobody can make your pledge disappear by passing on a false copy of it.
- When a hunter confirms a kill you had only heard about, your board no longer takes pledges with an older date, as it does right after you log in.

## 0.1.2

- Sending the same pledge again with a later date no longer gets a payer out of paying.
- A pledge or claim with an old date on it is only believed in the first minutes after you log in.

## 0.1.1

Everybody you play with should update too. This version refuses bounties above the new limits, which 0.1.0 can still post.

- Bounties in chat are links now. Hover one for the terms, click it to open the board on it, or shift-click a poster to link it yourself.
- One player can put up to 50 gold on a bounty, and it runs for 12 hours to 3 days. You can have 5 open at once.
- Boards fill faster at login, because bounties that ended without a kill are no longer passed around for two weeks.
- A pledge made after the kill doesn't count, and an honest one no longer gets lost when the kill comes right after somebody logs in.
- You can cancel a bounty again after a crash lost your last raise.
- "Not mine" on a lost record no longer blocks the next one.
- Gold for an item or an enchant isn't taken for a bounty payment, and gold taken back out of a trade isn't either.
- With "Share sightings" off, posting a bounty doesn't send what you saw of the target.
- Map pins keep their size when you switch maps.
- Options you open in a fight come up after it.
- "Forget" on a grudge asks first.

## 0.1.0

First test version.

- Post a bounty on an enemy player, pledge gold on somebody else's, claim a hunt and record the payment.
- Kills come from the game's own event, with a kill code and a screenshot. You can report one by hand when the game doesn't tell.
- Payment by trade or mail turns the contract to "Paid" for both sides.
- Wanted players are marked on nameplates, in tooltips and on the world map.
- The Grudges page keeps who killed you, and Reputation shows who pays.
