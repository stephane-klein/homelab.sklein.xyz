'use strict';

// Copy the Actual Budget data volume to a consistent snapshot directory.
// SQLite databases go through the online backup API; other files are copied
// as-is. The restic container then uploads the directory to Scaleway S3.

const fs = require('node:fs');
const path = require('node:path');
const Database = require('better-sqlite3');

const sourceDir = process.env.SOURCE_DIR || '/data';
const snapshotDir = process.env.SNAPSHOT_DIR || '/snapshot';

// SQLite journal files belong to the live database. They are not copied: the
// online backup already contains a consistent view of each database.
const SKIPPED_SUFFIXES = ['-wal', '-shm', '-journal'];

function listFiles(dir, prefix = '') {
  const entries = fs
    .readdirSync(dir, { withFileTypes: true })
    .sort((a, b) => a.name.localeCompare(b.name));
  const files = [];

  for (const entry of entries) {
    const relative = prefix ? path.join(prefix, entry.name) : entry.name;
    const absolute = path.join(dir, entry.name);
    if (entry.isDirectory()) {
      files.push(...listFiles(absolute, relative));
    } else if (entry.isFile()) {
      files.push({ relative, absolute });
    }
  }

  return files;
}

async function snapshotSqlite(source, destination) {
  const sourceDb = new Database(source, {
    readonly: true,
    fileMustExist: true,
  });
  try {
    sourceDb.pragma('busy_timeout = 15000');
    await sourceDb.backup(destination);
  } finally {
    sourceDb.close();
  }

  const checkDb = new Database(destination, { readonly: true });
  try {
    const result = checkDb.pragma('integrity_check', { simple: true });
    if (result !== 'ok') {
      throw new Error(`integrity_check failed for ${source}: ${result}`);
    }
  } finally {
    checkDb.close();
  }
}

async function main() {
  const accountDb = path.join(sourceDir, 'server-files', 'account.sqlite');
  if (!fs.existsSync(accountDb)) {
    throw new Error(`missing ${accountDb}`);
  }

  let sqliteCount = 0;
  let copiedCount = 0;

  for (const file of listFiles(sourceDir)) {
    if (SKIPPED_SUFFIXES.some((suffix) => file.relative.endsWith(suffix))) {
      continue;
    }

    const destination = path.join(snapshotDir, file.relative);
    fs.mkdirSync(path.dirname(destination), { recursive: true });

    if (file.relative.endsWith('.sqlite')) {
      await snapshotSqlite(file.absolute, destination);
      sqliteCount += 1;
      console.log(`snapshot ${file.relative}`);
    } else {
      fs.copyFileSync(file.absolute, destination);
      copiedCount += 1;
      console.log(`copy     ${file.relative}`);
    }
  }

  if (sqliteCount === 0) {
    throw new Error('no SQLite database found in the source volume');
  }

  console.log(
    `Done: ${sqliteCount} SQLite snapshots, ${copiedCount} copied files`,
  );
}

main().catch((error) => {
  console.error(`Backup snapshot failed: ${error.message}`);
  process.exit(1);
});
