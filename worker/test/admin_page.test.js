// The admin page (public/admin.html) offers the app's icons by id: they must
// be AppIcon's ids in lib/settings/app_icon.dart, in its order.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

test("the admin page's icons are the app's", () => {
  const dart = readFileSync(new URL('../../lib/settings/app_icon.dart', import.meta.url), 'utf8');
  const enumBody = dart.match(/enum AppIcon \{([\s\S]*?);/)[1];
  const app = [...enumBody.matchAll(/^\s+\w+\('(\w+)', '[^']*'\)/gm)].map((m) => m[1]);
  const page = readFileSync(new URL('../public/admin.html', import.meta.url), 'utf8');
  const listed = JSON.parse(page.match(/const ICONS = (\[[^\]]*\]);/)[1].replaceAll("'", '"'));
  assert.ok(app.length > 10);
  assert.deepEqual(listed, app);
});
