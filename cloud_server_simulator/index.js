import express from "express";
import chalk from "chalk";
import cors from "cors";
import dotenv from "dotenv";

dotenv.config();

const app = express();
const PORT = process.env.PORT || 3001;
let status = false;

app.use(cors());
app.use(express.json({}));

function formatPayload(data, indent = 2) {
  const spacing = " ".repeat(indent);

  if (Array.isArray(data)) {
    let output = "";
    data.forEach((item, idx) => {
      output += `${spacing}${chalk.dim("-")} ${chalk.gray(`#${idx + 1}`)}\n`;
      output += formatPayload(item, indent + 2);
    });
    return output;
  }

  if (data && typeof data === "object") {
    let output = "";
    for (const [key, value] of Object.entries(data)) {
      if (Array.isArray(value)) {
        output += `${spacing}${chalk.blue.bold(key)} ${chalk.magenta(`(${value.length})`)}\n`;
        output += formatPayload(value, indent + 2);
      } else if (value && typeof value === "object") {
        output += `${spacing}${chalk.blue.bold(key)}\n`;
        output += formatPayload(value, indent + 2);
      } else {
        const printable =
          value === null ? "null" : value === undefined ? "undefined" : value;
        output += `${spacing}${chalk.green(key)}: ${chalk.white(printable)}\n`;
      }
    }
    return output;
  }

  const printable =
    data === null ? "null" : data === undefined ? "undefined" : data;
  return `${spacing}${chalk.white(printable)}\n`;
}

app.post("/ingest", (req, res) => {
  const timestamp = new Date().toLocaleString();
  const isEmptyObject =
    !Array.isArray(req.body) &&
    typeof req.body === "object" &&
    Object.keys(req.body || {}).length === 0;
  const isEmptyArray = Array.isArray(req.body) && req.body.length === 0;

  console.log(
    chalk.yellow.bold(`\n=== NEW DATA RECEIVED [${timestamp}] ===\n`),
  );

  if (
    req.body === undefined ||
    req.body === null ||
    isEmptyObject ||
    isEmptyArray
  ) {
    console.log(chalk.red("  [!] Received Empty Payload"));
  } else {
    console.log(formatPayload(req.body));
  }

  console.log(chalk.yellow("----------------------------------------"));
  res.status(200).json({
    status: status ? "on" : "off",
  });
});

app.post("/bulb/status", (req, res) => {
  const { status: s } = req.body || {};
  status = s.toLowerCase() === "on";
  res.status(200).json({ status: status ? "on" : "off" });
});

app.get("/bulb/status", (req, res) => {
  res.status(200).json({ status: status ? "on" : "off" });
});

app.use((err, req, res, next) => {
  console.error(chalk.red("Error handling request:"), err);
  res.status(500).json({ status: "error" });
});

app.listen(PORT, () => {
  console.log(
    chalk.cyan.bold(
      `Cloud Simulation Backend running on http://localhost:${PORT}`,
    ),
  );
  console.clear();
  console.log(
    chalk.dim("Waiting for IoT telemetry... @") + chalk.green(`${PORT}`),
  );
});
