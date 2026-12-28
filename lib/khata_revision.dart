// Counts the changes this device makes to shops' balances. The booker's khata, customers and home
// figures are kept in memory for a few minutes; a change here makes them read again.
int _khataRevision = 0;

/// Figures read at an earlier revision are out of date.
int get khataRevision => _khataRevision;

/// Call after saving, changing or deleting anything that counts in a balance (an invoice, a khata
/// entry), or adding a shop.
void khataChanged() => _khataRevision++;
