-- The polls the app shows, and one vote per install of the app on each.
CREATE TABLE IF NOT EXISTS polls (
  id TEXT PRIMARY KEY,
  question TEXT NOT NULL,
  -- JSON: [{"id": "...", "title": "...", "icon": "<AppIcon id, optional>"}]
  -- [] for a question answered in words.
  options TEXT NOT NULL,
  starts INTEGER NOT NULL, -- milliseconds since 1970
  ends INTEGER NOT NULL
);

CREATE TABLE IF NOT EXISTS votes (
  poll TEXT NOT NULL REFERENCES polls(id),
  -- A random id the app made when it first opened a poll; nothing else
  -- about the phone or the person.
  install TEXT NOT NULL,
  -- The option's id, or what was written in answer to a question.
  option TEXT NOT NULL,
  at INTEGER NOT NULL,
  PRIMARY KEY (poll, install)
);
