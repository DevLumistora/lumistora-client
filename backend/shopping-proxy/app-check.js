"use strict";

const admin = require("firebase-admin");

if (!admin.apps.length) {
  admin.initializeApp();
}

const appCheck = admin.appCheck();

function appCheckEnforced() {
  return (process.env.APP_CHECK_ENFORCE || "true").trim().toLowerCase() !== "false";
}

async function requireAppCheck(req, res, next) {
  if (!appCheckEnforced()) return next();

  const token = req.get("X-Firebase-AppCheck");
  if (!token) {
    res.status(401).json({ error: "Missing App Check token." });
    return;
  }

  try {
    req.appCheck = await appCheck.verifyToken(token);
    next();
  } catch {
    res.status(401).json({ error: "App Check verification failed." });
  }
}

module.exports = { requireAppCheck, appCheckEnforced };
