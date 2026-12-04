// Unit tests for shared Firebase auth/token bootstrap in tool/push_auth.js.
// Runs via: node --test tool/push_auth.test.mjs

import { describe, test } from 'node:test';
import assert from 'node:assert/strict';

import { resolveFirebaseAuth } from './push_auth.js';

describe('resolveFirebaseAuth', () => {
  const sampleSa = {
    project_id: 'sa-proj',
    client_email: 'x@test.iam.gserviceaccount.com',
    private_key: 'k',
  };

  test('throws when FIREBASE_SERVICE_ACCOUNT is missing everywhere', async () => {
    const prev = process.env.FIREBASE_SERVICE_ACCOUNT;
    delete process.env.FIREBASE_SERVICE_ACCOUNT;
    try {
      await assert.rejects(
        () => resolveFirebaseAuth({}, {}),
        /FIREBASE_SERVICE_ACCOUNT is required/,
      );
    } finally {
      if (prev !== undefined) process.env.FIREBASE_SERVICE_ACCOUNT = prev;
    }
  });

  test('parses JSON string serviceAccount, resolves projectId, and invokes mintToken', async () => {
    let mintedArgs = null;
    const mintToken = async (sa, fetchImpl, nowMs) => {
      mintedArgs = { sa, fetchImpl, nowMs };
      return 'minted-tok';
    };
    const fakeFetch = async () => new Response('{}', { status: 200 });

    const res = await resolveFirebaseAuth(
      { FIREBASE_SERVICE_ACCOUNT: JSON.stringify(sampleSa) },
      { mintToken },
      fakeFetch,
      123456,
    );

    assert.equal(res.projectId, 'sa-proj');
    assert.equal(res.token, 'minted-tok');
    assert.deepEqual(res.sa, sampleSa);
    assert.equal(mintedArgs.nowMs, 123456);
    assert.equal(mintedArgs.fetchImpl, fakeFetch);
  });

  test('prefers env.FIREBASE_PROJECT_ID and falls back to default project id', async () => {
    const mintToken = async () => 'tok';
    const overrideRes = await resolveFirebaseAuth(
      { FIREBASE_SERVICE_ACCOUNT: sampleSa, FIREBASE_PROJECT_ID: 'override-proj' },
      { mintToken },
    );
    assert.equal(overrideRes.projectId, 'override-proj');

    const noProjSa = { client_email: 'x@test.iam.gserviceaccount.com', private_key: 'k' };
    const defaultRes = await resolveFirebaseAuth(
      {},
      { serviceAccount: noProjSa, mintToken },
    );
    assert.equal(defaultRes.projectId, 'asafra-church-portal');
  });

  test('preserves options receiver when calling options.mintToken', async () => {
    const options = {
      fixtureToken: 'bound-tok',
      async mintToken() {
        return this.fixtureToken;
      },
    };
    const res = await resolveFirebaseAuth(
      { FIREBASE_SERVICE_ACCOUNT: sampleSa },
      options,
    );
    assert.equal(res.token, 'bound-tok');
  });
});
