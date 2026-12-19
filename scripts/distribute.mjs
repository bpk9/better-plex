import { readFileSync, appendFileSync } from 'node:fs';
import { sign } from 'node:crypto';
import { setTimeout as delay } from 'node:timers/promises';

const { APP_ID, GROUP_ID, BUILD_NUMBER, ASC_KEY_ID, ASC_ISSUER_ID, ASC_KEY_PATH } = process.env;
const privateKey = readFileSync(ASC_KEY_PATH);
const encode = value => Buffer.from(JSON.stringify(value)).toString('base64url');

function token() {
  const now = Math.floor(Date.now() / 1000);
  const header = encode({ alg: 'ES256', kid: ASC_KEY_ID, typ: 'JWT' });
  const payload = encode({ iss: ASC_ISSUER_ID, iat: now, exp: now + 600, aud: 'appstoreconnect-v1' });
  const message = header + '.' + payload;
  const signature = sign('sha256', Buffer.from(message), { key: privateKey, dsaEncoding: 'ieee-p1363' });
  return message + '.' + signature.toString('base64url');
}

async function api(path, body) {
  const url = new URL(path, 'https://api.appstoreconnect.apple.com/v1/');
  if (url.origin !== 'https://api.appstoreconnect.apple.com') throw Error('Unexpected API origin');
  for (let attempt = 0; attempt < 5; attempt++) {
    const response = await fetch(url, {
      method: body ? 'POST' : 'GET',
      headers: { Authorization: 'Bearer ' + token(), 'Content-Type': 'application/json' },
      body: JSON.stringify(body),
      signal: AbortSignal.timeout(30000),
      redirect: 'error',
    });
    if (response.ok) return response.status === 204 ? null : response.json();
    if ((response.status === 429 || response.status >= 500) && attempt < 4) {
      await delay(10000 * (attempt + 1));
      continue;
    }
    const { errors } = await response.json();
    throw Error(response.status + ': ' + errors.map(e => e.detail || e.title).join(', '));
  }
}

const group = await api('betaGroups/' + GROUP_ID + '?include=app');
if (!group.data.attributes.isInternalGroup || group.data.relationships.app.data.id !== APP_ID) {
  throw Error('Expected an internal group belonging to this app');
}

async function findBuild() {
  const query = new URLSearchParams({ 'filter[app]': APP_ID, 'filter[version]': BUILD_NUMBER });
  const result = await api('builds?' + query);
  if (result.data.length > 1) throw Error('Ambiguous build number');
  return result.data[0];
}

async function assigned(build) {
  let path = 'betaGroups/' + GROUP_ID + '/builds?limit=200';
  while (path) {
    const page = await api(path);
    if (page.data.some(item => item.id === build.id)) return true;
    path = page.links?.next;
  }
  return false;
}

const deadline = Date.now() + 30 * 60 * 1000;
let added = false;
while (Date.now() < deadline) {
  const build = await findBuild();
  const state = build?.attributes.processingState;
  console.log('Build', BUILD_NUMBER, state || 'awaiting processing');
  if (state === 'FAILED' || state === 'INVALID') throw Error('Apple rejected the build');
  if (state === 'VALID') {
    if (build.attributes.expired) throw Error('Build expired');
    if (!added && !(await assigned(build))) {
      await api('betaGroups/' + GROUP_ID + '/relationships/builds', {
        data: [{ type: 'builds', id: build.id }],
      });
      added = true;
    }
    const detail = await api('builds/' + build.id + '/buildBetaDetail');
    const status = detail.data.attributes.internalBuildState;
    console.log('Internal testing:', status);
    if (status === 'IN_BETA_TESTING' && await assigned(build)) {
      const url = 'https://appstoreconnect.apple.com/apps/' + APP_ID + '/testflight/ios/' + build.id;
      const summary = '[Build ' + BUILD_NUMBER + '](' + url + ') is in internal testing.\n';
      appendFileSync(process.env.GITHUB_STEP_SUMMARY, summary);
      console.log(summary);
      process.exit(0);
    }
    if (status === 'MISSING_EXPORT_COMPLIANCE') throw Error('Apple requires export compliance information');
  }
  await delay(20000);
}
throw Error('Timed out waiting for Apple to confirm internal testing');
