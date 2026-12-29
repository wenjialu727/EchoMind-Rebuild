import unittest
import sqlite3
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]


class Consent(unittest.TestCase):
    def test_generation_compare_and_swap(self):
        source = (ROOT/'iOS/App/AdviceAccess.swift').read_text(encoding='utf-8')
        self.assertIn('Int64(Date().timeIntervalSince1970*1000)', source.replace(' ', ''))
        query = source.split('static let consentSQL = """')[1].split('"""')[0]
        db = sqlite3.connect(':memory:')
        db.executescript((ROOT/'Resources/001_initial.sql').read_text())
        write = lambda state, n: db.execute(query, ('v1', state, n + 1, 1234, n)).rowcount
        self.assertEqual(write('granted', 0), 1)
        self.assertEqual(write('revoked', 0), 0)
        self.assertEqual(write('revoked', 1), 1)
        self.assertEqual(write('granted', 2), 1)
        self.assertEqual(write('revoked', 1), 0)
        self.assertEqual(db.execute('SELECT decision,generation FROM consent').fetchall(), [('granted', 3)])
        db.close()


if __name__ == '__main__':
    unittest.main()
