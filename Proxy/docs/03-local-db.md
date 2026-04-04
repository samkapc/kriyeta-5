# 03 - Local Database Module

- Use SQLite or JSON file logging (choose leanest for Pi Zero); wrap with small helper.
- Schema fields: timestamp, original_payload, cleaned_payload, removed_keys.
- Provide insertLog(entry), fetchRecent(limit), stats (total requests, total blocked keys).
- Ensure durability with minimal writes; consider log rotation/size cap.
