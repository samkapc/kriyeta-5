#include <ESP8266WiFi.h>
#include <ESP8266HTTPClient.h>
#include <ArduinoJson.h>

const char *STATUS_URL = "http://192.0.0.4:3006/bulb/status";
// const char *STATUS_URL = "http://10.184.31.166:3005/bulb/status";

const char *WIFI_SSID = "vivo V23 5G";
const char *WIFI_PASSWORD = "ssssssss";


const unsigned long POLL_INTERVAL_MS = 100;
const unsigned long WIFI_RETRY_MS = 5000;
const unsigned long WIFI_ERROR_GRACE_MS = 12000;
const unsigned long WIFI_FORCE_REBEGIN_MS = 30000;
const unsigned long WIFI_SKIP_LOG_MS = 10000;
const bool DEBUG_LOG = true;
const bool LED_ACTIVE_LOW = false;
const bool WIFI_DISABLE_SLEEP = true;

const int RED_PIN = D6;
const int GREEN_PIN = D7;
const int BLUE_PIN = D5;

WiFiClient wifiClient;
unsigned long lastPollMs = 0;
unsigned long lastWifiRetryMs = 0;
unsigned long wifiDisconnectedSinceMs = 0;
unsigned long lastWifiSkipLogMs = 0;
unsigned long lastWifiOutageLogMs = 0;
wl_status_t lastWifiStatus = WL_IDLE_STATUS;

int toLedPwm(int pwm)
{
  pwm = constrain(pwm, 0, 1023);
  if (LED_ACTIVE_LOW)
  {
    return 1023 - pwm;
  }
  return pwm;
}

void writeRgb(int rPwm, int gPwm, int bPwm)
{
  analogWrite(RED_PIN, toLedPwm(rPwm));
  analogWrite(GREEN_PIN, toLedPwm(gPwm));
  analogWrite(BLUE_PIN, toLedPwm(bPwm));
}

void debugPrint(const String &msg)
{
  if (DEBUG_LOG)
  {
    Serial.println(msg);
  }
}

const char *wifiStatusText(wl_status_t status)
{
  switch (status)
  {
  case WL_IDLE_STATUS:
    return "WL_IDLE_STATUS";
  case WL_NO_SSID_AVAIL:
    return "WL_NO_SSID_AVAIL";
  case WL_SCAN_COMPLETED:
    return "WL_SCAN_COMPLETED";
  case WL_CONNECTED:
    return "WL_CONNECTED";
  case WL_CONNECT_FAILED:
    return "WL_CONNECT_FAILED";
  case WL_CONNECTION_LOST:
    return "WL_CONNECTION_LOST";
  case WL_WRONG_PASSWORD:
    return "WL_WRONG_PASSWORD";
  case WL_DISCONNECTED:
    return "WL_DISCONNECTED";
  default:
    return "WL_UNKNOWN";
  }
}

int toPwm(int channel, int brightness)
{
  channel = constrain(channel, 0, 255);
  brightness = constrain(brightness, 0, 100);
  long value = (long)channel * brightness * 1023L;
  return (int)(value / 255L / 100L);
}

void applyBulbState(const String &status, int brightness, int r, int g, int b)
{
  brightness = constrain(brightness, 0, 100);

  if (!status.equalsIgnoreCase("on"))
  {
    writeRgb(0, 0, 0);
    debugPrint("Applied state: OFF");
    return;
  }

  int rPwm = toPwm(r, brightness);
  int gPwm = toPwm(g, brightness);
  int bPwm = toPwm(b, brightness);
  writeRgb(rPwm, gPwm, bPwm);

  debugPrint(
      "Applied state: ON b=" + String(brightness) +
      " rgb=(" + String(r) + "," + String(g) + "," + String(b) + ")");
}

void pollBulbState()
{
  if (WiFi.status() != WL_CONNECTED)
  {
    unsigned long now = millis();
    if (now - lastWifiSkipLogMs >= WIFI_SKIP_LOG_MS)
    {
      lastWifiSkipLogMs = now;
      debugPrint("Skip poll: WiFi not connected");
    }
    return;
  }

  HTTPClient http;
  if (!http.begin(wifiClient, STATUS_URL))
  {
    debugPrint("HTTP begin failed");
    return;
  }

  http.setTimeout(3000);

  int code = http.GET();
  debugPrint("GET /bulb/status -> HTTP " + String(code));
  if (code == HTTP_CODE_OK)
  {
    String payload = http.getString();
    debugPrint("Payload: " + payload);

    StaticJsonDocument<256> doc;
    DeserializationError err = deserializeJson(doc, payload);
    if (!err)
    {
      String status = String((const char *)(doc["status"] | "off"));
      int brightness = doc["brightness"] | 100;
      int r = doc["rgb"]["r"] | 255;
      int g = doc["rgb"]["g"] | 255;
      int b = doc["rgb"]["b"] | 255;
      applyBulbState(status, brightness, r, g, b);
    }
    else
    {
      debugPrint("JSON parse failed: " + String(err.c_str()));
    }
  }
  else
  {
    if (code <= 0)
    {
      debugPrint("HTTP transport error: " + http.errorToString(code));
    }
    String body = http.getString();
    if (body.length() > 0)
    {
      debugPrint("HTTP error body: " + body);
    }
  }

  http.end();
}

void ensureWiFi()
{
  if (WiFi.status() == WL_CONNECTED)
  {
    wifiDisconnectedSinceMs = 0;
    return;
  }

  unsigned long now = millis();
  if (wifiDisconnectedSinceMs == 0)
  {
    wifiDisconnectedSinceMs = now;
  }

  if (now - wifiDisconnectedSinceMs >= WIFI_ERROR_GRACE_MS)
  {
    if (now - lastWifiOutageLogMs >= WIFI_SKIP_LOG_MS)
    {
      lastWifiOutageLogMs = now;
      debugPrint("WiFi outage exceeded grace period");
    }
  }

  if (now - lastWifiRetryMs < WIFI_RETRY_MS)
  {
    return;
  }

  lastWifiRetryMs = now;

  if (now - wifiDisconnectedSinceMs >= WIFI_FORCE_REBEGIN_MS)
  {
    debugPrint("WiFi hard reconnect (disconnect + begin)...");
    WiFi.disconnect();
    WiFi.begin(WIFI_SSID, WIFI_PASSWORD);
    // WiFi.begin(WIFI_SSID);
    return;
  }

  debugPrint("WiFi reconnect attempt...");
  WiFi.reconnect();
}

void reportWiFiStatus()
{
  wl_status_t currentStatus = WiFi.status();
  if (currentStatus == lastWifiStatus)
  {
    return;
  }

  lastWifiStatus = currentStatus;
  if (currentStatus == WL_CONNECTED)
  {
    wifiDisconnectedSinceMs = 0;
    debugPrint("WiFi connected, IP: " + WiFi.localIP().toString());
    return;
  }

  if (wifiDisconnectedSinceMs == 0)
  {
    wifiDisconnectedSinceMs = millis();
  }

  debugPrint("WiFi status changed: " + String(wifiStatusText(currentStatus)) + " (" + String((int)currentStatus) + ")");
}

void setup()
{
  pinMode(RED_PIN, OUTPUT);
  pinMode(GREEN_PIN, OUTPUT);
  pinMode(BLUE_PIN, OUTPUT);
  analogWriteRange(1023);
  writeRgb(0, 0, 0);

  Serial.begin(115200);
  delay(100);
  debugPrint("Booting...");

  WiFi.mode(WIFI_STA);
  if (WIFI_DISABLE_SLEEP)
  {
    WiFi.setSleepMode(WIFI_NONE_SLEEP);
    debugPrint("WiFi sleep mode: NONE");
  }
  WiFi.setAutoReconnect(true);
  WiFi.persistent(false);
  debugPrint("Connecting to WiFi SSID: " + String(WIFI_SSID));
  WiFi.begin(WIFI_SSID, WIFI_PASSWORD);
  // WiFi.begin(WIFI_SSID);

  lastPollMs = millis() - POLL_INTERVAL_MS;
}

void loop()
{
  reportWiFiStatus();
  ensureWiFi();

  unsigned long now = millis();
  if (now - lastPollMs >= POLL_INTERVAL_MS)
  {
    lastPollMs = now;
    pollBulbState();
  }
}