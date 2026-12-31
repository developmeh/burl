# Export, copies and sync

[Guide](README.md)

How to get notes out of burl, hand a copy of a notebook to another machine, and bring changes back. For people using the desktop app; the command-line equivalents are noted where they exist.

## Export

In the menu (F10), **Save and export >** holds three exports (SQL, Markdown, and a copy without attachments) and **Publish HTML...**, each into a file or folder you choose. The window stays usable while it runs and the footer shows "exporting...".

- **Export SQL...** writes the whole notebook as an SQL script.
- **Export Markdown...** writes every note as its own file in its own format: `.md` for markdown, `.txt` for plain and todo.txt, a code note's own extension. The tree becomes folders: a note with children or attachments is a folder holding its own file, with its attachments beside it. A `[[link]]` becomes a relative markdown link. An attachment or a code note whose name would read as a database's side file is written under a changed name (in Publish HTML, attachments only): `trip.burl.png` becomes `trip_burl.png`, and `trip.db-wal` becomes `trip.db-wal.txt`.
- **Without attachments...** writes a smaller `.burl` that keeps each attachment's name and size but not its contents. The original is untouched.
- **Publish HTML...** writes a static site (`index.html` plus a page per note), drawn as burl draws your notes. The chooser asks for relative or absolute links. Notes titled Header and Footer, directly under the top note, become the header and footer of every page and get no page of their own. Command line: `burl-backend publish-html`.

Attachments missing from such a copy show as "absent" in the ATTACHMENTS section. `burl-backend rehydrate` fetches them back from a host that has them; there is no menu entry for that.

## Read a notebook as a folder

On Linux, `burl-mount NOTEBOOK FOLDER` shows a notebook's notes as files in an empty folder, so grep, an editor or a file manager can read them. Without `--write` the files are read-only, and the notebook is not changed. It runs until you press Ctrl-C in its terminal or run `fusermount3 -u FOLDER`, which removes the files.

`burl-mount --write NOTEBOOK FOLDER` also lets a saved file change its note. *Every note in the notebook can then be replaced by any program you run.* Writing over a file with `>` or `cp` replaces the note's text. If the note changed after your program read it, burl merges the two. Where both changed the same word it asks: the note keeps its line, and yours waits on a card. See [When another writer changes a line you have open](remarks-and-questions.md#when-another-writer-changes-a-line-you-have-open). Where burl cannot tell what your program read, it may ask more, or replace the text and keep the old version in History. A program that dies while it writes can leave the part it had written as the note's text; History keeps the text from before. `man burl-mount` says which saves are refused, where their text is kept, and how `--note` limits the folder to one note.

It needs FUSE 3 and is off until you switch it on. With Nix, `programs.burl-mount.enable = true;` installs it, from the flake's `nixosModules.burl-mount` or `homeManagerModules.burl-mount`. The NixOS module also sets up FUSE. With home-manager, set `programs.fuse.enable = true;` in the NixOS configuration, or install your system's fuse3 package. To try it once: `nix profile install 'git+https://git.sr.ht/~ninjapanzer/burl#burl-mount'`.

Any program you run can read the folder. Indexers, backup tools and cloud sync programs may copy what they find there. Do not run build or test tools inside a mounted notebook that somebody else wrote.

Each file a program opens is logged in `~/.local/state/burl/`, in `mount-reads.log` and, for searches, `mount-search-reads.log`. Look in both. The logs show what honest programs opened: any program that runs as you can edit them.

## Hand a copy to another machine

To open your notebook on a second computer, choose menu F10 > **Serve**, which opens the "Serve, pull or send" panel. **Start** shares a frozen copy of the open notebook. The panel shows an address, a fingerprint and, for the first 5 minutes, a six-digit code that changes every 30 seconds. The other computer needs the address and the current code. After that no code works until you press **Show a code**, which shows one for 5 minutes more; **Hide** ends it sooner. While none shows, the panel names the last computer that tried to connect, with the time. Show a code only if you know who that is.

- By default only this computer can connect. Tick "Allow connections from other devices on this network (LAN)" to let others connect. Serving that way also announces the notebook's name on the network, as the next section describes.
- Tick "Let other devices send changes back" to allow upload; otherwise the host is read-only.
- A browser that opens the address gets a sign-in page asking for the code, which must be showing when you type it. The sign-in ends when the code stops showing: when you press Hide, or after its 5 minutes. Then the page asks for a code again. A link from **Import into my burl** that burl has not used yet ends with it. Showing the code again while it still shows, with `burl-backend code notes.burl`, starts the 5 minutes over and keeps the browser signed in. On a [router](#serve-several-notebooks-from-one-place-the-router) you allow each sign-in, and it lasts until 8 hours pass with no visit. It works only from the address the browser signed in from, so a browser whose address changes signs in again. A code signs in one browser. A second browser, or another burl, then needs the next code, up to 30 seconds later. After signing in it can download the notebook, hand it to its own burl with **Import into my burl** (burl asks before merging anything), or upload a copy back. Upload is refused unless sending changes back is ticked. Another burl can send a notebook back from its own Serve panel, as [Send to a host](#send-to-a-host) describes.

When a code is used, burl says so until you answer: in the panel under the code, in the footer while the panel is closed, and on the notebook's page in the router window. Each line has the time, the address and what was done, such as "14:32  192.168.1.77 fetched this whole notebook"; it shows for your own use too. An address does not prove which computer it was. **It was me** clears the lines on the screen. **End access** ends the code, every browser sign-in, every link that is not fetched yet and every pairing request that still waits for Allow, and stops a download still under way. Computers and phones that are paired go on. What was already fetched stays with whoever fetched it. burl keeps these lines only while it runs with that notebook open, and the router only while its service runs. `burl-backend serve` and a router with no window show no such notice.

The fingerprint the panel shows, such as `v2:Q8rT1mZk...`, belongs to this computer's serve key. burl creates the key the first time you serve and reuses it every time after. Pull, Send, the phone and `burl-backend` show the same fingerprint for this computer, so you can compare it with what the other screen shows. A computer that pulls from yours remembers the key, and refuses a later pull if it changes. What one burl sends another is encrypted: a pull, a send, a sync, a pairing and the code. The page in a browser is not encrypted. Anyone who sees the code can fetch the notebook. The command line equivalent is `burl-backend serve`. It shows no code when it starts. At a terminal, press Enter to show one for 5 minutes; it prints each new code while it shows. From any terminal, `burl-backend code notes.burl` shows the code of the serve of that file, and `burl-backend code` alone lists what is showing and starts none. Run anywhere but a terminal, such as from a systemd unit, serve prints no codes, because anyone who can read that output could use them. `--print-code` prints them anyway, and they are then in that file or journal.

While it serves, the panel says when this computer's key is not signed yet: "This computer's key is not signed yet. Phones and computers cannot pair, and paired ones cannot sync, until it is." Press **Sign this computer's key** to sign it with your own key, through ssh-agent, as Accept signs a pairing. Phones and computers paired with this one then keep its key, and know it is yours. One signature covers every notebook with the same owner key. Until then a paired Pull, Send or Sync stops with "nixos has not signed its key. Sign its key on nixos, then sync again. Nothing was sent or fetched.", and Pair stops with "nixos has not signed its key. Sign its key on nixos, then pair again." A computer that uses a code can still pull and send. On a computer with no window, run `burl-backend sign-key notes.burl`, or `burl-backend router sign-key` for a router.

Two burls exchange notes only when both are updated, because an older burl cannot use the encrypted connection. An updated burl stops at an older one before it sends the code or anything else, also where you pulled before: Pull says "Update burl on 192.168.1.40, then pull again.", Send says "Update burl on 192.168.1.40, then send again." and Pair says "Update burl on 192.168.1.40, then pair again." It names the address, because it has not asked that computer for its name. A paired Pull, Send or Sync stops with "Update burl on nixos, then sync again. Nothing was sent or fetched." An older burl that asks an updated one is told "Your burl is too old for nixos. Update it, then try again." Update burl on both computers and try again. If home accepts a pairing but the machine that answered is not one home signed for, the wait ends at once with "Pairing stopped. Nothing was kept here."; pair again.

### What serving on the network announces

While burl serves with the LAN box ticked, it announces itself with mDNS, the way printers are found on a network. Other burls then show it in their "Computers" list, described below. Anyone on the same local network can see:

- the notebook's file name and this computer's name, such as "notes on nixos";
- the address and port it serves on;
- the fingerprint of this computer's serve key, and its older fingerprint for burls that have not updated.

The notes themselves and the code are never announced. Routers do not forward the announcement, and burl answers a question for it only from a computer on your local network: a computer that reaches yours across a router or over a VPN gets no answer. Two setups count as local anyway. A virtual network that behaves like a LAN, such as ZeroTier, is local to burl, and a router set to relay mDNS between networks passes on questions from every network it relays.

When you click **Stop**, burl tells the network it has stopped, and other burls with the list open drop your notebook from it about a second later. Opening another notebook or quitting burl stops serving the same way. If burl stops without telling the network, for instance because it crashed, other lists mark it **not answering** within about 40 seconds instead.

If your computer's address changes while burl serves, as when a laptop joins another Wi-Fi network or a dock, burl announces the new address within about 5 seconds, and other lists show your notebook at it. While your computer has no network, burl announces nothing, and starts again when the network returns. A computer on two networks at once, such as Wi-Fi and a dock, is announced on both, each at its address there, and a VPN does not take the announcement off your local network.

If the LAN box is unticked, or you never serve, burl announces nothing. No setting serves on the network without announcing. On a shared or public network, leave the LAN box unticked: the page in a browser is not encrypted, and ticking it also tells everyone on the network the notebook's name.

## Pull from a host

In the same panel, type the host's address and code and click **Pull**, then **Fetch**. The copy is downloaded and the import preview opens. Instead of typing the address, you can pick the host from the list under the code field. If the other computer runs a newer burl that keeps something yours does not know, nothing is kept and burl says so: upgrade burl on this computer.

Pull brings changes into the notebook you have open, so the two need a shared history. If they share none, burl says so and fetches nothing. To have their notebook anyway, get it as a file of its own.

## Get a notebook from another computer

Getting a notebook saves the other computer's notebook as a new file here and opens it. It does not change the notebook you have open.

Start in any of these places:

- **Get notebook...** in the File menu (F10).
- **Get a notebook from another computer** on the empty page of a window with no file. burl asks the network only once you press it.
- **Get notebook...** on a row of the "Computers" list in the Serve panel.
- **Get notebook from this address...**, which appears in the Serve panel when you have typed an address that no row lists.

The first two show the "Computers" list by itself; **Type an address...** under it opens the Serve panel with the cursor in the address field. Escape closes the list.

burl then asks where to save the notebook, with its name filled in, in the folder of the notebook you last had open. A file that is already there is never written over. Next, press **Show a code** on the other computer, type the code here and press **Get**; a computer you are paired with needs no code. If the notebook the other computer serves is the one you have open, burl says so first and asks before it makes a second copy.

When the notebook has opened and you needed a code, burl offers to pair with that computer, so that no code is needed next time.

### The "Computers" list

![The Serve, pull or send panel with nothing typed yet. Under the address and code fields, the Computers list reads "next look in 12 s" beside a Look again button, and lists three rows: "burl on pauls-mbp (Qm9u)", "notes on nixos (ab12)" and "notes on nixos (c7E0)", each with its address and port 7373 below it, the tag unverified and a Get notebook... button at the right.](img/serve-on-this-network.png)

**Computers** lists the burls announcing on your network. It also lists each host you have pulled from before, if the host answers when burl tries it. A row such as "notes on nixos (ab12)" gives the notebook's file name, the computer's name, and the first four characters of its serve key's fingerprint. The line under it is the address and port. The list asks the network over and over while it is open, and each round of asking is called a look.

The computers this notebook syncs with are listed as soon as Serve opens, the last synced first, each with its whole address and when it was last synced, or when it was paired if no sync has finished yet. An empty address field is filled with the first one's address, and no code is needed for it. Opening Serve asks each of those addresses at once, also one outside this network, as it does the hosts you pulled from. Such a row reads **asking...** until the computer answers, and **not answering** if it does not. It keeps its place in the list, and a computer found on the network does not add a second row.

Each row has a **Get notebook...** button (see [Get a notebook from another computer](#get-a-notebook-from-another-computer)). The tags at the right say where a row came from, and whether it still answers:

- **recent host**: you have pulled from it before. burl contacts each of these directly at its address, so it finds them even over a VPN, which announcements do not cross. Unless it is also heard on the LAN, its name is the one it had at your last pull, and the line under it says when, such as "name from last pull, 2 days ago". If you typed its address, the address is its name. A recent host that stops serving stays listed and turns **not answering**.
- **not answering**: it did not answer the last two looks. This tag replaces the others.

A row that answers has one more tag:

- **trusted**: this notebook is paired with that computer, and a Pull, Send or Sync that this computer signed has finished with it. burl remembers it after you close the window.
- **sync to finish**: this notebook is paired with that computer, and no signed Pull, Send or Sync has finished with it yet. Click **Pull** to finish.
- **unverified**: any other computer.

A row for a computer this notebook is paired with also reads **open here**, beside **trusted** or **sync to finish**, unless that computer has said its copy is a different notebook.

The one you are pulling from, getting from or sending to shows **pulling**, **getting** or **sending** instead. A row is unverified because any computer on the network can announce any name. In the picture, the two "notes on nixos" rows have different fingerprints, ab12 and c7E0, so they are two different computers. A row tells you only that a burl claims that name. The code is still what lets you pull, so read it off the other computer's screen or get it from the person whose notebook it is.

Click a row and burl fills in its address and moves the cursor to the code field. Type the code, then click **Pull** and **Fetch** as usual. While a fetch runs, rows ignore clicks. burl hides any row that carries this computer's own serve key, so your own server is not listed.

A look lasts 3 seconds. The first starts when the panel opens, and another starts 15 seconds after each one ends. **Look again** starts one now, and is grayed out while one is running. While the panel is open, burl listens on UDP port 5353 for announcements and connects to each recent host to see whether it is still there. When the panel closes, it stops listening and starts no new connections.

When a look finds nothing, the list shows one of three reasons:

- "This machine cannot ask the network." This computer cannot send the question onto the local network, which is expected when a VPN such as WiFiman carries its traffic. Type the address instead.
- "Inbound mDNS is filtered on this machine." Answers cannot reach this computer, usually because a firewall drops UDP port 5353. Allow that port, or type the address.
- "Nothing is serving on this network." The question went out, and no burl answered within 3 seconds.

Under each reason, the list says how many recent hosts it tried and that none answered, or, if you have never pulled, that there are none to try yet.

burl keeps the hosts you have pulled from in a file called `recent_hosts`, in burl's settings folder (see [Settings and the command line](settings-and-command-line.md)). It is updated each time a pull finishes. Delete the file to forget them.

### When the computer's key is not the one burl kept

burl keeps the key of each computer you pull from, and compares it before it sends anything. If another key answers, it stops, and the message names the file and the line to remove if you know why the key changed, such as after installing that computer again. If you do not know why, stop there and ask the person whose computer it is.

At a computer you are paired with, burl can check more. It asks whether nixos's owner signed the new key, goes on if so, and stops if not. A code in the code field makes no difference there, because burl does not use it at a paired computer.

An import link names the key of the computer it came from, and burl pulls only if that key answers. It does not say who made the link, so open only links you were expecting.

### An address that starts with https://

You can put a web server, such as Caddy or nginx, in front of a burl that serves, and give people its `https://` address. The web server decrypts what passes, so burl's own encryption ends there. As soon as you type such an address, Pull, Send, Pair, **Add a person** and the phone say what that means: "The web server at burl.example.com can read and change what passes, the code included. burl cannot check the computer behind it." burl keeps no key from an `https://` address. If it already keeps one for that name, it stops when another answers. Because no key is kept, Pull and Send on a computer still ask for the code after you pair at such an address.

The web server must run on the computer that serves, and must pass requests to burl at `127.0.0.1` with their headers unchanged. If it changes `Host`, a browser that comes to it by `http://` cannot sign in or send a notebook back. burl turns away unencrypted requests between burls from any other address, this computer's own network address included. Three setups need care:

- **A web server on another computer** does not work for Pull, Send or sync. A browser can still use it. Run the web server on the computer that serves.
- **A web server in a container**, or burl in one, reaches burl from the container network's address and not from `127.0.0.1`. Give both the same network, such as `--network host`, or put both in one container.
- **A port forwarder on the serving computer**, such as `socat` or an SSH tunnel's far end, makes requests from elsewhere arrive from `127.0.0.1`. The encrypted connection between two burls passes through one unchanged. But burl then cannot tell another computer's unencrypted request from your web server's, so forward the port only over a connection you trust, or use the web server.

## Send to a host

To send the open notebook to a computer that is serving, use the same panel. Type the host's address and code, or pick the host from the list, and click **Send**. burl first asks the host what history the two notebooks share. Nothing is sent to a host that shares none. The panel then shows the host's fingerprint and what will be sent, and the button reads **Send now**. While the copy uploads, the panel counts what has gone, and Start and Pull wait.

The host merges what arrives straight away. Changes that do not conflict land in its notebook. A line changed on both sides keeps the host's text and waits in the host's conflicts list, and the panel says how many are waiting. A fork is the usual thing to send home this way.

If changes you pulled from that computer still wait in **Proposals**, nothing is sent until you answer them. Otherwise your version of those lines would replace theirs before you had chosen.

The host must be serving with "Let other devices send changes back" ticked; otherwise it refuses, and the panel says what to tick on that computer. If nothing answers at the address, nothing is sent, and the panel names the route that needs no network: copy the file to that computer and use **Import from a copy...** there. Command line: `burl-backend send`.

## Sync with a paired computer

To pair, type the other computer's address and code under Serve and press **Pair**. When its owner presses **Allow**, burl pulls from it once by itself, and the import preview opens. The panel says when that first sync has finished. If it did not finish, the panel says why; click **Pull** to finish.

After that, Pull and Send on this notebook sign for it at that computer, and do not use a code you type. **Pair** says that the two are already paired. If that computer no longer knows the pairing, for instance because its copy of the notebook was replaced, Pull and Send say so, and a code and Pair work there again.

Once this notebook is paired with a computer, and burl knows where it answers, the footer shows **Sync**, left of **nav** and **src**. Click it, and burl brings that computer's changes in, then sends yours. No code is asked for and no panel opens. The footer says what moved each way. If two copies of a notebook were separated before burl 1.77, Sync fetches the whole notebook every time.

- Changes that conflict with yours wait in **Proposals**, and yours are not sent until you answer them. Then click **Sync** again.
- The button reads **Sync !** until a sync finishes whole. If one did not finish, open Serve to see why.
- If you have a panel open, or another program is using the notebook, the changes are put in once that is over.
- With two or more paired computers, Sync uses the one you last paired with, pulled from, sent to or synced with. Use Serve to reach another one.

burl learns where a computer answers when you pair with it, or when you pull from it or send to it without a code. A computer that only connects to this one has no address here, so click Sync on that computer instead. The addresses are in a file called `synced.json`, in burl's settings folder. Delete the file to forget them.

## Serve several notebooks from one place: the router

Serve shares the notebook that is open. To keep several notebooks available to your phone and other computers all the time, without a window open on each, attach them to the router: one background service that serves every attached notebook on one port (7374), each at its own address, `/n/` and the notebook's name, and each with its own six-digit code. The code for one notebook opens no other. The command line is `burl-backend router`; the router window and, on a Mac, the second app **burl router** manage it without typing.

**Open port 7374 in the firewall** of the computer that runs the router, or a phone on your network gets "No answer" and nothing is sent. Plain `serve` uses port 7373, so a firewall rule that lets `serve` through does not cover the router. On NixOS, add the port to `/etc/nixos/configuration.nix` and rebuild:

    networking.firewall.allowedTCPPorts = [ 7374 ];

Other firewalls need the same rule for TCP port 7374.

**The router window** is `burl-router`. It comes in the Linux tarball and in the Nix package, beside `burl-ui`. It lists the attached notebooks and their state, and its header says where the service listens, who can reach it and for how long it has been up.

On Linux the window is in your applications menu as **burl router**, with burl's icon: `install.sh` and `burl-register-desktop` add it beside burl's own entry, and `install.sh --uninstall` takes it out. With Nix, `nix run 'git+https://git.sr.ht/~ninjapanzer/burl#install-router'` adds only the router's entry, pointing at a link Nix keeps and does not collect; run it again after an upgrade. A new entry that appears after `nix profile upgrade` may not show in your desktop's panel or applications menu until you log out and back in, or restart the panel (on Budgie, `budgie-panel --replace`). The entry only opens the window: it does not start the service at login. For that, run the service as a systemd user unit (`homeManagerModules.burl-router` sets one up).

- **Attach a notebook...** asks for the notebook's file and the name it goes by in the address. Type or paste the path, or press **Choose...** to browse for it: the list shows folders and notebook files, and picking a file fills in the path and the name. The name follows the file's name until you edit it. If the service says no, its sentence stays in the form.
- **Detach...** asks first, for the row you selected. Its address stops answering at once, and the router forgets the notebook and its code. The file is not changed, and the keys of phones already paired stay in it, so attach it again, here or on another router, and those phones sign in without a code.
- **Receiving** is on the page you open from a notebook's row with **Pairings...**, beside its code. It is a box, "Let other devices send changes back", and it is off until you tick it: with it off, a phone can fetch the notebook but not send changes to it. Each notebook has its own box, and the router saves the choice and serves the notebook again with it. Command line: `burl-backend router receive NAME on|off`, which edits the saved list when no router is running. Changes that cannot merge are not decided here. They wait in the notebook until you open it in burl, and the page says how many are waiting. A phone can always ask for a fork of a note, to add a notebook, with no box for it.
- **key not signed** beside a serving notebook means this computer's key is not signed for it. The notebook's page has **Sign this computer's key**, which works as the Serve panel's button does.
- **Held forks...**, on the same page, lists the forks that notebook holds for phones, newest first, each with **Forget**. It is the Held forks window of burl-ui, for a notebook the router serves. Forgetting asks first, because it cannot be undone.
- **Copy address** puts the selected notebook's address on the clipboard: by the machine's name when the service listens on every interface, by `127.0.0.1` when it does not.
- **Start the service now** appears when nothing answers. It starts `burl-backend router` and says when that did not work.
- **Who can reach this router** is a box, "Allow connections from other devices on this network (LAN)". Off, only this computer reaches the router and nothing is announced on the network. Ticking it saves the choice, and a running service only takes it up when it restarts, so the window says so and offers **Restart the service**: it stops the service, gives a supervisor (a systemd or launchd unit) two seconds to bring it back, and otherwise starts it itself, with the router's default settings. Command line: `burl-backend router lan on|off|status`.

**On a Mac**, the zip carries **burl router.app** beside burl.app, with an icon in the menu bar. Its menu opens the router window and starts or stops the service. **Start at login** is off until you tick it; ticking it installs two launch agents, and unticking removes them. **Quit burl router** stops the service too, and it stays stopped. INSTALL.txt in the zip says how to install it.

A router notebook's code works only while it shows. From a terminal, `burl-backend code recipes` shows the code of the notebook named recipes for 5 minutes, with the router's words under it. Running that command, like pressing **Show a code**, makes the code home's own and starts its 5 minutes over, also when a phone started it, so it is not a way to only look. `burl-backend code recipes --hide` ends it. `burl-backend code` alone lists which notebooks show a code and starts none.

A router that runs without a window cannot show a pairing request, so pair a phone from a terminal as yourself: `burl-backend router pairs` lists the requests, and `accept` and `refuse` answer them. A browser that types a router notebook's code waits for Allow the same way and reads nothing until then: `pairs` lists it, `accept` and `refuse` answer it, `burl-backend router links` lists the browsers signed in to a notebook, and `burl-backend router sign-out` ends one. A pairing belongs to one notebook: a phone paired with one notebook of the router is not paired with the others, and is paired again for each. The router also compacts a notebook it serves when it stops, or when `burl-backend router compact` asks. `burl-backend router sign-key` signs this computer's key from a terminal, and `accept` signs it too when the notebook has none. Every command is in burl-backend(1).


To share one note and what belongs with it, rather than the whole notebook, right-click the note and choose **Fork...**. The dialog lists what goes in the fork, with a count beside each box: the note's children, the notes it links to, the notes that link to it, and this notebook's guidance for the note, including what the notes above it say. It names the notes before anything is written. **Fork** writes a new `.burl` holding only those notes. The window stays on this notebook, and the footer names the file and how many notes it holds.

In the fork, notes that came only because they are linked sit in a folder note, **Linked from home**. Files attached to those notes go with them; a shortcut to a file elsewhere on this computer does not. A link to a note that was left out stays in the text and shows as missing. The guidance sits on the fork's top note, where GUIDANCE marks it "from home, read-only", and it cannot be edited there. No other note is in the file, including in its history. This notebook keeps a record of the fork, so the file can come back later with **Import from a copy...**, below. Another copy of this notebook can take it back too, if it holds the forked notes as they were when the fork was made, which a copy that has synced with this one since then does. A copy that does not refuses, and says to import the fork where it was made or to sync with that copy first. Command line: `burl-backend fork`.

## Forks held for a phone

A serve started with `--forks=true` makes a fork when a phone asks for one, and this notebook keeps it until the phone's next sync retires it. A phone that lost its copy leaves one behind. **Held forks...** in Settings (Ctrl/Cmd+,) lists them, newest first, with the note, when it was served, whether it came back, and how much space forgetting it would free. **Forget** asks first and cannot be undone; a phone that still holds the copy can still send its changes home and pull a new fork. Command line: `burl-backend forks` and `burl-backend forget`.

## The phone app

The Android app reads a notebook that a computer serves, with the notebook's own copy on the phone. Install it from the release page (the release notes say how), and serve the notebook from burl's Serve panel or from the router above.

- **Update the computer first.** An updated phone stops at a computer on an older burl and says so. An add says "Update burl on nixos, then add it again.", Pair says "Update burl on nixos, then pair again.", and Sync says "Update burl on nixos, then sync again. Nothing was sent or fetched." Nothing is lost. A home on an older notebook format also refuses a copy from a phone with the newer one. Update burl there, then try again.
- **Add and pair with one code.** In the app, **Add a notebook** lists what your network serves. At home, press **Show a code**. Then type the six digits on the phone (they change every 30 seconds), and the app adds the notebook and asks home to pair in the same step; home shows the phone's name and five words, and you press **Accept** there. After that, Sync asks for no code.
- **A paired phone can ask home for a code.** In the app, open the notebook's menu in **Notebooks** and tap **Show a code**. The phone shows the six digits home shows, for typing on another computer. If none shows, one starts and runs for 5 minutes; if one already shows, the phone gets that one, and asking does not make it last longer. Home names the phone that asked, on the Serve panel, on the router's page and in `burl-backend code`. Phones can start 10 codes of a notebook in 24 hours; showing one at home gives them 10 again.
- **Stop beside that phone ends what it asked for.** **Stop**, **Revoke key** or ending the phone's key ends a code the phone started, stops the digits it was given from working and signs out browsers that signed in while they did. If home's own code was showing, someone reading it aloud just then may be told it is wrong until the digits change.
- A phone can show a code again after somebody at home presses **Hide**. **Stop** beside the phone ends that. Whoever holds your unlocked phone can use its code to copy the whole notebook to another computer.
- If home accepts but the machine that answered is not one home signed for, the pairing strip reads "Pairing stopped · Pair again" and nothing is kept.
- **A pairing belongs to one notebook of one home.** The phone keeps each one, and removing a notebook from the phone keeps its pairing, so adding that notebook again needs no Accept. **This phone** lists the kept pairings, with **Forget** on one no notebook uses; home still lists the phone until you remove it there. A pairing made before this release is not accepted: pair again.
- **Guidance that waits does not stop a sync.** While a change to a note's guidance waits for you to accept it at home, the phone gets the text you last accepted. If you never accepted one, the copy holds one line that says the guidance is missing and where to accept it, and an assistant working in that copy is told its rules are not complete. Neither comes back home. If guidance is turned off at home, it is off in the copy too, and turning it on or off in the copy changes nothing at home.
- **A picture opens full screen.** Tap a picture or a diagram in a note. At fit size, swipe to page through the note's pictures; double-tap to zoom in on that spot and double-tap again to fit. A picture that is also a link opens the viewer, and its link moves to the long-press sheet.
- **The drawer opens on the note you are in.** **Collapse all** folds the tree, **Show current** opens the notes above the open one, and a **You are here** strip names its whole path. A note's page shows the whole path too, each part a link.
- **A sync keeps going when you leave.** Tap **Sync** and it carries on with the screen off or with another app in front, as a task Android keeps alive. While it runs, a notification reads "Syncing" and the notebook's name, says what the sync is doing, and has a bar and **Cancel**. The first time you sync, burl first explains on a sheet ("Let burl show sync progress?", **Not now** or **Continue**), then Android asks for its notification permission. When the sync ends and burl is not in front, the notification becomes the result ("Synced", then "Up to date" or how many answers merged, or that a conflict waits at home); tap it to see that sync's entry.
- **Cancel stops it.** **Cancel** is on burl's own strip and on the notification, which works from the lock screen. The sync stops at its next progress report, the notification turns into "Sync canceled" (or goes away if burl is in front), and the chip reads "canceled" beside home's name until a sync gets through. Whatever home had already taken stays taken, and this copy stays as it was.
- **Android can stop a sync.** If Android ends it, the notification says "Sync stopped by Android" with **Sync again**, the chip reads "stopped", and nothing retries on its own. Android does not cut off a sync that keeps reporting progress, so this is rare; it was not seen in a 24-minute sync with the screen off.
- **Without the notification, the sync still runs.** If you tap **Not now** or deny the permission, a sync still runs, with no notification, and the strip says "Keeps running only while burl is open." Allow it in Android's settings for burl if you want to see a sync that runs in the background.
- **Sync history.** The drawer's **Sync history** row, above **This phone**, shows the last sync; open it for this notebook's last 200 syncs, newest first, each with its time, what happened (synced, already current, no answer, canceled, stopped by Android, or why home did not take it) and, for a sync nobody watched, "screen off". Tap one for its sheet: how long it took, and the notes that changed, each by its title then. The result notification and the snackbar's **See what** open the same sheet.

A Sync that is running keeps going when the screen rotates.

## Bring changes back

Menu F10 > **Import from a copy...** and choose a copy of this notebook (one made with **Save as...** under **Save and export >**, one pulled from a host, or a plain file copy). A preview shows what would change. Nothing merges until you click **Apply**. Changes that combine cleanly land at once. Two changes to different words of one line combine; two changes to the same word wait for you. Update burl on every computer before you merge between them. An older burl still joins two changes to the same word, and can write text nobody typed. Changes that cannot be combined wait, and the footer says so: "copy 3f2a: 7 changes applied, 2 wait for you [ Proposals ]". Click **[ Proposals ]**, or choose menu F10 > **Proposals**, to open the Proposals pane in place of the note and its context column. Each waiting item has **Mine**, **Theirs** and **Edit...**, and **Theirs for the rest** or **Mine for the rest** answers the remaining items at once. **Undo** on an answered item puts back only what that answer changed, and **Undo them**, which took the whole arrival back, is turned off for now: a sync afterward could delete text on your other computer. **Name...** in the pane's header names the copy that sent it, such as "my laptop", and **Trust...** opens its settings: trust it, then pick a policy. **Sender wins**, **Home wins** and **Primary machine** settle what a trusted sender's copies contest as they arrive, each with its own **Undo**; **Guarded**, the default, leaves every item for you. Only you trust a sender, one at a time: linking one of your machines does not trust the copies it sends. A policy applies from the next arrival on. When a copy arrives again before you answered everything, its earlier arrival stays in the list, gray and read-only, under the newer one. Lines both copies moved, each differently, wait as one item that shows the lines before and on each side. While a proposal is open, F10 shows **Proposals** where it showed **Resolve conflicts (N)**. There is no "keep both" option. A merge keeps the Archive whole: a note that ends up inside it, under a folder either side archived, comes in read-only with that folder, and a note one side moved out of an archived folder stays editable where it was moved. Without the window, `burl-backend merge` applies the copy and `burl-backend resolve` takes `mine` or `theirs` for each queued conflict.

A copy that something other than burl has changed can be stopped instead: "This copy does not match its own record of its notes. Nothing was merged." Under that line, **Import unsigned** opens the same preview with the copy's record rebuilt from its lines, and the preview says so. A copy taken this way has no sender: no computer's name, trust or policy applies to it, and anything both sides changed waits for you. The copy file itself is not changed. A fork cannot be imported this way. Neither can a copy that the Serve panel's Pull fetched: get that file from the other computer and use **Import from a copy...**. In a terminal, `burl-backend merge PATH COPY --rebuild-record` does the same after you type `rebuild`.

Attachments merge like text. A file added in one copy arrives in the other, and a file deleted in one copy is deleted in the second, unless that copy changed the file. The preview counts them, in a line such as "1 attachment, 51 B". When both copies attached different files under one name, your file stays and the conflict is queued with both sides: **Keep mine** drops the other file and **Take theirs** puts it in place.

When both copies of a [board](tasks.md) moved cards between its lanes, each copy's moves land. A card that both copies moved, to different lanes, stays in your lane for now and the conflict is queued: **Resolve conflicts (N)** names the card and its lanes, and **Keep in** a lane puts it at the end of that lane without changing anything else on the board. When one copy removed a table column that the other copy wrote in, the conflict panel asks before that column's text goes, row by row.

The preview also lists what the copy brings about who is linked. A line such as "1 link statement(s)" counts the copy's halves of a machine link, and a row `link  studio-mac: half arrived, yours not signed` names each. A row `revoked  laptop-2: key ended by studio-mac` is a machine whose key the copy ends, and `revoked  this machine: key ended by studio-mac` is this machine's own key. Apply takes the whole copy, so Cancel is how to look before deciding. A half that arrives for a key already ended is listed as `kept  laptop-2: its half ignored, key ended here` and counts for nothing. "N run record(s)" counts the scheduled-recipe runs the copy carries. See [Link your machines, and end one's key](settings-and-command-line.md#link-your-machines-and-end-ones-key) and [Run a recipe on a schedule](recipes.md#run-a-recipe-on-a-schedule).

The preview also says whose trust the copy changes. A line such as "2 trust change(s)" counts the people and agents whose level on this computer is different after Apply, and a row names each, before the rows of notes: `trust  Dana wn3N...HHg: trusted by studio-mac` is a person one of your linked machines added, with part of their key and the machine whose record decides it. The other words are `verified`, `raised to trusted`, `lowered to verified` and `removed`; for an agent, `its guidance counts` and `its guidance stops counting`. A name in quotes, such as `"Dana"`, is one this computer first sees in this copy: go by the key, not the name. When a row adds or raises a person to trusted, a line under the rows says what that gives. A record that does not count on this computer has no row. After a Sync, which has no preview, the footer says the same: "Synced with studio-mac at 14:32: 2 changes came in, yours were sent. Trust: Dana trusted by studio-mac." See [Trust other people's keys](settings-and-command-line.md#trust-other-peoples-keys).

Step by step: [Reintegrate a copy](../how-to/reintegrate-a-copy.md).

A copy is matched to your notebook by stable ids, and the merge needs a shared earlier state; see [stable ids and history](notebooks-and-tree.md#stable-ids-and-history).

## Questions this page answers

- How do I export my notes to markdown, HTML or SQL?
- How do I make a smaller copy without attachments?
- How do I share one note and its children, without the rest of the notebook?
- How do I share a notebook with my other computer?
- How do I get a notebook that is on another computer?
- How do I send a fork home without carrying the file?
- How do I serve several notebooks at once, and keep serving them?
- How do I let my phone reach the router, and how do I stop it?
- How do I show a router notebook's code from a terminal, and hide it again?
- Where do the router window and the Mac menu bar item come from?
- Why does Send say nothing was sent?
- What is the six-digit code in the Serve panel?
- How do I find a burl on my network without typing its address?
- What do trusted, sync to finish and unverified mean in "Computers"?
- What does burl announce when I serve on the network, and how do I serve without announcing?
- Why does the list say "Nothing is serving on this network"?
- How do I make burl forget the hosts I have pulled from?
- How do I merge changes from a copy back in?
- What does "N conflicts" in the footer mean?
- How do I search or read my notes with grep or an editor?
