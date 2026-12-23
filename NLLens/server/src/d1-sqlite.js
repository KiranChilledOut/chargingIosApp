// A D1-shaped database over Node's built-in SQLite, for tests and local
// development. Implements the part of the D1 API the relay uses — prepare,
// bind, first, all, run, batch — with D1's result shapes, and runs batches
// in a transaction the way D1 does.
//
// Not bundled into the Worker: only dev.js and the tests import it.

import { readFileSync } from 'node:fs';
import { DatabaseSync } from 'node:sqlite';

const schemaURL = new URL('../schema.sql', import.meta.url);

export function openDatabase(path = ':memory:') {
  const db = new DatabaseSync(path);
  db.exec(readFileSync(schemaURL, 'utf8'));
  return new D1Database(db);
}

class D1Database {
  constructor(db) {
    this.db = db;
  }

  prepare(sql) {
    return new D1Statement(this.db, sql, []);
  }

  async batch(statements) {
    this.db.exec('BEGIN');
    try {
      const results = statements.map((statement) => statement.execute());
      this.db.exec('COMMIT');
      return results;
    } catch (error) {
      this.db.exec('ROLLBACK');
      throw error;
    }
  }

  async exec(sql) {
    this.db.exec(sql);
    return { count: 1, duration: 0 };
  }
}

class D1Statement {
  constructor(db, sql, values) {
    this.db = db;
    this.sql = sql;
    this.values = values;
  }

  bind(...values) {
    return new D1Statement(this.db, this.sql, values.map((value) => (value === undefined ? null : value)));
  }

  async first(column) {
    const row = this.db.prepare(this.sql).get(...this.values) ?? null;
    if (row && column !== undefined) return row[column] ?? null;
    return row ? { ...row } : null;
  }

  async all() {
    return this.execute();
  }

  async run() {
    return this.execute();
  }

  /** Synchronous, so a batch can run inside one transaction. */
  execute() {
    const statement = this.db.prepare(this.sql);
    const returnsRows = /^\s*(select|with)\b/i.test(this.sql) || /\breturning\b/i.test(this.sql);
    if (returnsRows) {
      const results = statement.all(...this.values).map((row) => ({ ...row }));
      return { success: true, results, meta: { changes: /^\s*select\b/i.test(this.sql) ? 0 : results.length } };
    }
    const outcome = statement.run(...this.values);
    return {
      success: true,
      results: [],
      meta: { changes: Number(outcome.changes), last_row_id: Number(outcome.lastInsertRowid) },
    };
  }
}
