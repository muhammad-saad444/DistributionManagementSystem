# depotOS

Distribution management for the office and its bookers: web and Android, in Flutter with Firebase.

## Where the code is

```
lib/
  main.dart            starts the app
  firebase_options.dart
  app/                 start-up, sign-in check, the office's and the booker's menus, app updates
  core/                used by every feature
    account/           who is signed in, their company and permissions
    data/              quick Firestore reads and saves
    providers/         lists shared by many screens (Riverpod)
    export/            Excel and print preview
    links/             opening links in the browser
    ui/                theme and shared widgets
  features/<name>/     one folder per part of the business (invoices, khata, inventory, ...)
    data/              reads and saves, calculations, printed layouts
    providers/         the feature's Riverpod providers, once it has some
    screens/           what the user sees
```

## Rules for new code

- Put it in the feature it belongs to. Only code that several features need goes in `core/`.
- Only `data/` and `providers/` talk to Firebase. Screens get lists that several of them share from
  providers (`core/providers/shared_lists.dart`), and call `data/` to read or save one thing.
  Some older screens still talk to Firebase directly and are being moved over one feature at a
  time; `test/folders_test.dart` has the list, and fails if a new one is added.
- Import with `package:an_agency/...`, and name files in `small_letters_with_underscores.dart`.

Tests are in `test/`. The server for "Ask depotOS AI" is in `server/ask`.
