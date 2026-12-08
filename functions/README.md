# depotOS Cloud Functions

Password resets to a booker's secondary email, approved by their admin (see `index.js`).

One-time setup (the project owner):

1. Firebase console → agency-a1546 → upgrade to the **Blaze** (pay-as-you-go) plan.
   At this size it normally stays within the free allowance.
2. Make a Gmail account for sending (or use an existing one), turn on 2-Step Verification,
   and create an **App password** (Google Account → Security → App passwords).
3. In this folder's parent (the app folder), set the two secrets (each asks for the value):

       firebase functions:secrets:set SMTP_USER --project agency-a1546
       firebase functions:secrets:set SMTP_PASS --project agency-a1546

   SMTP_USER is the Gmail address, SMTP_PASS its app password.
4. Install and deploy:

       cd functions && npm install && cd ..
       firebase deploy --only functions --project agency-a1546
