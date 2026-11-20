# Recipes and templates

[Guide](README.md)

How to write a short list of steps that burl runs for you, such as filing yesterday's tasks or making today's journal note from a template. For people who repeat the same tidying in a notebook.

## Write a recipe

A recipe is a note whose lines are steps. Set a note's format to **recipe** (right-click it in the tree > Format), start it with `Recipe: <name>`, and write one step per line:

    Recipe: Start the day
    Make note "{today}" under [[Journal]] from template [[Day template]] as today_note
    Move open tasks of "home" from [[Inbox]] to today_note

The built-in steps that change notes and files are these. Each braced word stands for a value you fill in:

- `Rename {note} to {title}`
- `Archive {note}`
- `Move open tasks of {project} from {note} to {note}`
- `Rename attachment {file} of {note} to {name}`
- `Move attachment {file} of {note} to {note}`
- `Make note {title} under {note} from template {note}`

A value is one of three things. A `[[link]]` names a note. A `"quoted"` value is text, a file name, a date such as `"{today}"`, or a note's path such as `"Journal > {today}"`. A bare name, such as `today_note`, is a name an earlier step gave its result, by ending with `as today_note`. Inside a quoted value, `{today}` and `{yesterday}` are typed as written, braces included, and burl fills in the date.

While you type, burl marks every line that would not run, with its reason: a name no earlier step set, a value of the wrong kind, or a line that matches no step. It also offers the steps that fit what you have typed.

A ```` ```recipe ```` fence in a markdown note holds steps too. burl marks its lines the same way, but only a recipe note has the run bar.

A notebook can add steps of its own: a recipe note that starts with `Verb: <pattern>` in place of `Recipe: <name>` defines a step other recipes can use.

## Run a recipe

A note whose format is recipe has a run bar under it.

- **preview** lists what a run would change and writes nothing. It works before you accept the recipe.
- **read and accept** has to be pressed before the first run. A recipe runs only after you accept it on this computer, and editing it asks again.
- **step through** is a real run that pauses after each step and shows every name it has set.
- **run** runs every step.

A run that fails stops at the failing line and keeps what it wrote. **undo this run** takes the whole run back in one step. It refuses if a note the run wrote has changed since, or if you have done something else after the run.

## Use a note as a template

Any note is a template. Making a note from one copies it, its children and its attachments, and fills in `{today}`, `{yesterday}` and `{title}` everywhere except inside code. Links among the template's children point at the copies. In a recipe run, `{today}` is the day the run started, even if it finishes after midnight.

The `Make note ... from template ...` step is how a recipe uses a template. An [assistant](ai-assistants.md) can make a note from a template too, and has tools for the other steps.

## Questions this page answers

- How do I automate a routine in my notebook?
- What steps can a recipe run?
- Can I see what a recipe will do before it runs?
- How do I undo a recipe run?
- How do I make a note from a template?
