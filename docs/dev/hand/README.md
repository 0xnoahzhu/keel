# The hidden hand: using the opened app without a screen

A picture shows how a page looks, a test of a view model shows that a value is right. Neither shows that a click arrives, that a field takes what is typed, or that a menu opens where it was asked for: on 2026-12-22 the first walk through the opened app found 164 such faults behind 750 passing tests (`docs/dev/reviews/WALK-1.md`). So every step that changes something a person can click, type or drag tries it with this tool before it is finished.

It opens a copy of the app built in this folder: the real app with its real event loop, on the simulated market. Keel itself opens with IB Gateway and nothing else (A112); `open.sh` gives such a copy `KEEL_TEST_SIMULATED=1`, which counts only beside `KEEL_HAND`. Its windows are transparent, it never becomes active, and the clipboard, the sounds, the notifications, the picture in the Dock, Touch ID and file panels are stand-ins that print what the app asked for. Its data lies in `.build/hand/run/NAME/`. Several copies with different names can run at once. This is the one exception from Rule 15 (nothing shows up on the owner's screen).

    zsh docs/dev/hand/prepare.sh            after every build you want to try (two seconds; it takes the debug build of this folder, and builds the mock gateway from the same source)
    zsh docs/dev/hand/open.sh NAME new      opens a hidden copy with an empty data folder (without "new" it keeps the data of its last run)
    zsh docs/dev/hand/open.sh NAME new chinese     the same, macOS set to Simplified Chinese
    zsh docs/dev/hand/open.sh NAME new long        the same on a test market: NVDA Jan 15 with 165 strikes, one held and one ordered far away
    zsh docs/dev/hand/open.sh NAME new trouble     the same day with an order of TWS, two cancels that IBKR refuses, a notice and a margin warning
    zsh docs/dev/hand/open.sh NAME new hang        it hangs once for four seconds, five seconds after it has opened: the log and `logs/aside` say where
    zsh docs/dev/hand/open.sh NAME new away        a start without a connection: nobody listens at the address of IB Gateway
    zsh docs/dev/hand/open.sh NAME new slow        the connection stands after ten seconds
    zsh docs/dev/hand/open.sh NAME new silent      IB Gateway never answers
    zsh docs/dev/hand/open.sh NAME new servers     IB Gateway is open and has no connection to IBKR
    zsh docs/dev/hand/open.sh NAME new euro        it is signed in to an account kept in euros, which Keel refuses
    zsh docs/dev/hand/do.sh NAME <<'EOF'    does the commands below, one per line, and prints what happened
    ...
    zsh docs/dev/hand/quit.sh NAME          ends this one copy (never end a process in another way)
    zsh docs/dev/hand/quit.sh NAME forget   the same, and deletes its data, its pictures and its output

Wait about 4 s after opening. At the end quit every copy you opened.

After a start with `away`, `silent`, `servers` or `euro` the item for the connection in the menu Simulate opens the IB Gateway of the simulated market (it takes every connection from then on) and connects; `Connect` in the banner tries again as things are. Without it Keel stays without a connection, and what it keeps can be used: lists, settings, the import of a statement, the lock, quitting.

## The rehearsal: the app over a mock gateway behind a real socket (A77)
    zsh docs/dev/hand/open.sh mock-1 new rehearse at 2026-12-22T10:30     window, store, `IBBroker`, socket, wire, mock gateway and back, on this Mac only

- The name begins with `mock-`. Reading only; with `orders` Keel may send (previews, orders, cancels, exercises), and only to this mock. `at` is New York time and the clock of both runs on from there; without it, it is now. Also `chinese`, `hang`, and one of `noprices`, `delayed`, `noprofit` (the profit of the account does not come until `profit on`), `readonly` (the Gateway's own switch), `live`, `two`, `euro`, `old`, `shut` (nobody listens), `adjusted` (two adjusted calls of AAPL are held). With `untyped` nobody has typed the address yet, as for a new person: `open.sh` prints it, and it is typed in Settings › Connection. Without `rehearse` the same copy opens on the simulated market with the same data.
- `zsh docs/dev/hand/gateway.sh mock-1 WORDS` lets something happen: `quiet`, `lively`, `drop`, `server off|on|on lost|on nohistory` (the last one: a 1102 that names the farm of the history as missing, and no question for history is answered until `history on`), `data off|on`, `history off|on`, `profit off|on`, `restart`, `sleep`, `wake`, `fill SYMBOL PRICE [SHARES]`, `price SYMBOL PRICE`, `foreign BUY|SELL SHARES SYMBOL LIMIT|MKT`, `refuse CODE TEXT`, `lose` (the next order arrives, its answer does not), `tell`, `refusecancel CODE TEXT`, `losecancel` (the next cancel is heard and not answered), `gone NUMBER` (the order with this permanent number is cancelled, as at TWS), `compete on|off`, `halt SYMBOL [off]`, `openorders off|on` (the list of open orders does not come, then late), `earlierprints off|on`, `untraded SYMBOL` (only the close, for lines opened from now on), `news SYMBOL HEADLINE`, `bulletin TEXT`, `account KEY VALUE`; `help` explains them.
- Look at the other side after every page: `messages` (what came in; "changing: 0" while reading only), `orders`, `faults` (what the mock could not read, the rules of IB that Keel broke, what was refused otherwise). The first two lists of `faults` stay empty.
- The market is the same every time. It has 19 stocks and funds with options and 4 indexes; everything else does not exist there. A day does not end in it: what crosses 8:00 PM keeps the figures of the day before.
- `quit.sh mock-1 stay` leaves the mock gateway there for a quarter of an hour: `open.sh mock-1 rehearse orders` without `new` opens Keel again on the same orders, at the time that has gone on meanwhile (A95). `quit.sh mock-1` ends it.
- `quit.sh` ends both. The program is `KeelRehearsal` (`Tests/KeelRehearsal`), built from the source of this folder and copied by `prepare.sh` (`rehearsal.sh`), which says so when it could not build it, or when the app is older than the source; it listens on 127.0.0.1 at a port that macOS picks and ends with the app.

## A copy on a real IB Gateway
For the coordinator alone and for the trial of `docs/dev/HOOKUP.md`; the sessions that build the steps never open one.

    zsh docs/dev/hand/open.sh real-1 gateway        also with chinese; with no other word, and under no other kind of name

- It connects where the person at this Mac has set it in Settings › Connection. `open.sh` takes `config/gateway.json` out of their Keel, reads nothing else there, and writes it into the home of the copy with client number 42 and reading only. The address is no argument, is never printed, and stands in no document. Without one, or with a file whose keys it does not know, no copy is opened.
- The copy gets `KEEL_READ_ONLY=1`: it may only read, whatever is pressed in it. That is the lock. In addition the hand refuses to press an enabled Confirm, Cancel Order, Cancel All, Exercise or Lapse, in both languages, by click, menu, Return or notice (`REFUSED`).
- In everything the hand prints the address is `(gateway)` and an account number `(account)`. `shot` and `zoom` make no picture while one of them can be read in a window (`NO PICTURE`). The hand reads what VoiceOver reads: a text that Keel draws and tells nobody is not found, so look at the first picture of a page yourself before it goes anywhere.
- A name that a simulated copy has used is refused, and `real-` names are for this alone. At the end `quit.sh real-1 forget`.
- To try the scripts without a Gateway, `KEEL_HAND_PERSON=FOLDER` stands for the home of an invented person with a made-up `gateway.json`.

## Commands
| Command | What it does |
|---|---|
| `shot NAME` | a picture of every window, one pixel per point; its path is printed: open it with Read. x,y in the picture are the x,y for the commands |
| `zoom NAME X Y W H` | a close-up, two pixels per point |
| `camera NAME` | a photograph of every window, two pixels per point, drawn by Core Animation as on the screen: only here Liquid Glass can be seen (`shot` shows it black or as a plain field). It shows the content only: the red, yellow and green buttons of the system stand beside it, in the title bar. Glass is flat in a window that is not in front, so look at it also after `front` and after dragging a panel out |
| `frame NAME` | the same with the title bar laid over the content where it really is, so with the three buttons; they are grey, because a hidden copy is never the app in front |
| `lights` | what AppKit says of the three buttons of every window: place, size, hidden or not, alpha |
| `stall X Y HOLD BLOCK [FLAGS]` | a press that lasts HOLD seconds while the main thread stands still for BLOCK seconds, its end waiting in the queue: what a button does to a person whose Keel hangs |
| `click X Y [cmd\|shift\|alt\|ctrl]`, `dbl X Y`, `right X Y`, `hover X Y` | the mouse, in points from the top left corner of the window; the class of the view that is hit is printed |
| `drag X1 Y1 X2 Y2` | press, move, let go; with ` hold` at the end the button stays down until `drop X Y` |
| `scroll X Y DX DY` | the wheel, in points |
| `tap TEXT`, `righttap TEXT`, `dbltap TEXT` | clicks what VoiceOver calls TEXT; `TEXT\|2` is the second one of that name |
| `key cmd+k`, `key esc`, `key return`, `key space`, `key tab`, `key shift+tab`, `key up`, `key delete`, `key b` | a key, sent the way macOS sends it: command keys to the views of the window, then to the menu bar |
| `type TEXT` | text into the field that has the keyboard; if none has it, it says so and sends single keys (as a person's typing would arrive) |
| `clear`, `focus` | empties the field; says who has the keyboard |
| `menu View > Trade`, `menus` | an item of the menu bar; the whole menu bar with shortcuts, dimmed items and items without effect |
| `pick TITLE` | chooses from a system pop-up menu that just opened (its items are printed); Keel's own menus are views: click them |
| `ax`, `find TEXT` | everything VoiceOver finds, with x,y and size; only what contains TEXT |
| `mark`, `changes` | remembers what is there; prints what appeared and disappeared since (numbers are replaced by #). `NOTHING CHANGED` after a click is a hint for a dead control, but texts that Keel draws itself are not seen here: look at a picture too |
| `windows`, `front N`, `size W H` | the windows; sends the commands to window N (0 = by itself); resizes |
| `minimize`, `unminimize`, `stack` | puts the window into the Dock (only while nobody is at the Mac: a tile appears there), opens every minimized one; every window from front to back as macOS has them, with the name and the picture the Dock is given and whether the content is hidden |
| `touchid yes\|no\|off`, `file PATH`, `clipboard` | what Touch ID answers; the file that a file panel gives; what was copied |
| `sweep X1 Y1 X2 Y2 S` | moves the pointer there and back twice for S seconds, sixty moves a second, and says what one move costs with everything that is drawn for it, in processor time and in instructions |
| `cpu` | the processor time and the instructions of the app since the last `cpu`. The time depends on the core and on what else runs; the instructions repeat within a few percent |
| `repeat N S COMMAND` | the command N times, S seconds apart (0.05 at least), for example `repeat 50 0.2 menu Simulate > Next Price Tick` |
| `notice`, `notice TITLE` | clicks the last notification of macOS, or presses its button TITLE (the buttons stand behind the line `NOTIFICATION`) |
| `background yes\|no` | the app is behind another one, as macOS would tell it: only then it sends notifications |
| `wait S` | seconds |

## Traps
- The app, the data, the output and the pictures of the copies lie in the temporary folder of the Mac, which a restart empties (then `prepare.sh` again); `.build/hand/run` is a link to it. An app that was opened may touch no file on an external drive without a question of macOS to the person at the Mac, and waits for the answer: give a copy no path on the drive.
- It shows what is there at one moment: no animation (moves happen at once), no blur of glass (glass looks like a plain see-through or opaque plate; that is not a fault), no pointer shape.
- Something that does not react may be the tool's fault. Before you call it a fault of the app, read the code that should react and say which line is the cause.
- Prices move by themselves. The time of the simulated day runs on from 1:52 PM ET, Friday, December 4, 2026.
- Between press and release of a click 0.09 s pass, as in life: what the app rebuilds in that time loses the click.
- `SOUND fill` in an answer: this sound of Keel would begin now. What gives way to a more serious one, or is one with the last, has no line here but one in the log (`do` `sound`). A PIN stands in the data folder of the copy and outlives it; `open.sh NAME new` begins without one. Use 135790 as the test PIN. A line `KEYCHAIN` in an answer is a fault: Keel does not use it.
- `DOCK ICON dark` in an answer: the app hands this look to the Dock (A86), at the start and with every change of light and dark. The real Dock hears nothing of it.
- After `click` on something that opens, give `wait 0.5` before the picture.
- The tool tells the app which of its windows is in front, as macOS would (A30): what belongs to the front window, such as `Keep on Top`, follows it.
- VoiceOver itself is not running: `ax` and `find` read the same tree that it reads.
