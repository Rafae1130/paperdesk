/// Another copy of the app has the library open. Two would not see each other's edits, and either could send an older
/// notes file to the cloud over a newer one.
class AlreadyOpen implements Exception {
  const AlreadyOpen();
}
