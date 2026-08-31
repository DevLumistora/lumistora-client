"use strict";

/**
 * Firebase Admin singletons.
 *
 * On Cloud Run the Admin SDK uses Application Default Credentials (the runtime
 * service account), so no key files live in the image. Admin access bypasses
 * Firestore/Storage security rules by design — all privileged share logic is
 * funneled through this service, and clients are denied direct rule access.
 */

const admin = require("firebase-admin");
const { config } = require("./config");

if (!admin.apps.length) {
  admin.initializeApp({
    projectId: config.projectId || undefined,
    storageBucket: config.storageBucket || undefined,
  });
}

const auth = admin.auth();
const db = admin.firestore();
const appCheck = admin.appCheck();

db.settings({ ignoreUndefinedProperties: true });

function bucket() {
  return admin.storage().bucket(config.storageBucket);
}

module.exports = {
  admin,
  auth,
  db,
  appCheck,
  bucket,
  FieldValue: admin.firestore.FieldValue,
  Timestamp: admin.firestore.Timestamp,
};
