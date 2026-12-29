'use strict';

// Check every SQLite database in a restored snapshot directory.
// The script runs inside the Actual image, which provides better-sqlite3.

const fs = require('node:fs');
const path = require('node:path');
const Database = require('better-sqlite3');

const snapshotDir = process.env.SNAPSHOT_DIR || '/snapshot';

function listSqliteFiles(dir, prefix = '') {
  const entries = fs
    .readdirSync(dir, { withFileTypes: true })
    .sort((a, b) => a.name.localeCompare(b.name));
  const files = [];

  for (const entry of entries) {
    const relative = prefix ? path.join(prefix, entry.name) : entry.name;
    const absolute = path.join(dir, entry.name);
    if (entry.isDirectory()) {
      files.push(...listSqliteFiles(absolute, relative));
    } else if (entry.isFile() && entry.name.endsWith('.sqlite')) {
      files.push({ relative, absolute });
    }
  }

  return files;
}

function countRows(db, table) {
  return db.prepare(`SELECT count(*) AS n FROM ${table}`).get().n;
}

function main() {
  const accountDb = path.join(snapshotDir, 'server-files', 'account.sqlite');
  if (!fs.existsSync(accountDb)) {
    throw new Error(`missing ${accountDb}`);
  }

  const files = listSqliteFiles(snapshotDir);
  let budgetCount = 0;
  let transactionCount = null;

  for (const file of files) {
    const db = new Database(file.absolute, {
      readonly: true,
      fileMustExist: true,
    });
    try {
      const integrity = db.pragma('integrity_check', { simple: true });
      if (integrity !== 'ok') {
        throw new Error(
          `integrity_check failed for ${file.relative}: ${integrity}`,
        );
      }

      const tables = new Set(
        db
          .prepare("SELECT name FROM sqlite_master WHERE type = 'table'")
          .all()
          .map((row) => row.name),
      );
      const details = [];

      if (tables.has('files')) {
        details.push(`files=${countRows(db, 'files')}`);
      }
      if (tables.has('transactions')) {
        const count = countRows(db, 'transactions');
        transactionCount = (transactionCount ?? 0) + count;
        details.push(`transactions=${count}`);
      }
      if (tables.has('categories')) {
        details.push(`categories=${countRows(db, 'categories')}`);
      }
      if (tables.has('messages_binary')) {
        // Actual stores budget data as compressed CRDT messages.
        details.push(`messages=${countRows(db, 'messages_binary')}`);
      }

      if (
        file.relative.startsWith('user-files/') &&
        file.relative.endsWith('.sqlite')
      ) {
        budgetCount += 1;
      }

      const suffix = details.length > 0 ? ` ${details.join(' ')}` : '';
      console.log(`  ${file.relative}: integrity=ok${suffix}`);
    } finally {
      db.close();
    }
  }

  if (budgetCount === 0) {
    throw new Error('no budget database found in user-files');
  }

  let summary =
    `SQLite verification passed: ${files.length} databases, ` +
    `${budgetCount} budgets`;
  if (transactionCount !== null) {
    summary += `, ${transactionCount} transactions`;
  }
  console.log(summary);
}

try {
  main();
} catch (error) {
  console.error(`Snapshot verification failed: ${error.message}`);
  process.exit(1);
}
