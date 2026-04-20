<template>
  <Tooltip />
  <!-- Neon Grid background -->
  <div id="login" :class="{ recaptcha: globalVars.recaptcha, 'halloween-theme': eventTheme === 'halloween' }">

    <!-- Halloween Background Elements (kept intact) -->
    <div v-if="eventTheme === 'halloween'" class="halloween-background">
      <div class="cloud cloud-1"></div>
      <div class="cloud cloud-2"></div>
      <div class="cloud cloud-3"></div>
      <div class="lightning-flash"></div>
      <svg class="lightning-bolt lightning-1" viewBox="0 0 50 250" xmlns="http://www.w3.org/2000/svg">
        <path d="M 25 0 L 20 60 L 28 60 L 18 100 L 24 100 L 15 150 L 22 150 L 10 250 L 35 140 L 28 140 L 38 95 L 30 95 L 40 50 L 32 50 Z" fill="#fff" opacity="0"/>
      </svg>
      <svg class="lightning-bolt lightning-2" viewBox="0 0 50 250" xmlns="http://www.w3.org/2000/svg">
        <path d="M 25 0 L 22 50 L 30 50 L 20 100 L 26 100 L 17 140 L 24 140 L 12 250 L 37 135 L 29 135 L 35 90 L 28 90 L 38 55 L 30 55 Z" fill="#fff" opacity="0"/>
      </svg>
    </div>

    <!-- Neon grid overlay (hidden during halloween) -->
    <template v-if="eventTheme !== 'halloween'">
      <div class="grid-bg" aria-hidden="true">
        <!-- Animated scan line -->
        <div class="scan-line"></div>
      </div>
      <!-- Corner glows -->
      <div class="glow glow-tl" aria-hidden="true"></div>
      <div class="glow glow-br" aria-hidden="true"></div>
    </template>

    <!-- Auth card -->
    <form class="neon-card" :class="{ 'tombstone': eventTheme === 'halloween' }" @submit="submit">

      <!-- Brand -->
      <div class="login-brand">
        <div class="brand-icon-wrap">
          <img :src="loginIconUrl" alt="Login Icon" class="login-icon" />
        </div>
      </div>
      <div class="login-brand brand-text">
        <h3>{{ loginName }}</h3>
        <span class="brand-sub">Secure File Storage</span>
      </div>

      <!-- Tab switcher (only when signup is enabled) -->
      <div v-if="signup && passwordAvailable" class="auth-tabs">
        <button type="button" class="auth-tab" :class="{ active: !createMode }" @click="createMode = false">
          Sign In
        </button>
        <button type="button" class="auth-tab" :class="{ active: createMode }" @click="createMode = true">
          Sign Up
        </button>
      </div>

      <!-- Transition between spinner and form -->
      <transition name="login-options" @before-enter="beforeEnter" @enter="enter" @leave="leave">
        <div v-if="inProgress" class="login-spinner-wrapper">
          <LoadingSpinner size="medium" />
        </div>
        <div v-else class="loginOptions no-padding" key="loginForm">

          <!-- ── Login form ── -->
          <div v-if="passwordAvailable && !createMode" class="password-entry">
            <div v-if="error !== ''" class="wrong-login neon-error">
              <span>{{ error }}</span>
            </div>
            <input autofocus class="neon-input" type="text" autocapitalize="off" v-model="username"
              :placeholder="$t('general.username')" />
            <input class="neon-input" type="password" v-model="password"
              :placeholder="$t('general.password')" />
            <div v-if="globalVars.recaptcha" id="globalVars.recaptcha"></div>
            <input class="neon-button" type="submit" :value="getLoginButtonValue()" />
          </div>

          <!-- ── Signup form ── -->
          <div v-if="passwordAvailable && createMode" class="password-entry">
            <div v-if="error !== ''" class="wrong-login neon-error">
              <span>{{ error }}</span>
            </div>
            <div class="neon-input-group">
              <i class="material-icons neon-input-icon">person</i>
              <input autofocus class="neon-input neon-input--icon" type="text" autocapitalize="off"
                v-model="username" placeholder="Username" required />
            </div>
            <div class="neon-input-group">
              <i class="material-icons neon-input-icon">email</i>
              <input class="neon-input neon-input--icon" type="email"
                v-model="email" placeholder="Email address" required />
            </div>
            <div class="neon-input-group">
              <i class="material-icons neon-input-icon">lock</i>
              <input class="neon-input neon-input--icon" type="password"
                v-model="password" placeholder="Password" required />
            </div>
            <div class="neon-input-group">
              <i class="material-icons neon-input-icon">lock_reset</i>
              <input class="neon-input neon-input--icon" type="password"
                v-model="passwordConfirm" placeholder="Confirm password" required />
            </div>
            <!-- Password strength indicator -->
            <div class="pw-strength" v-if="password">
              <div class="pw-strength-bar">
                <div class="pw-strength-fill" :style="{ width: pwStrength.pct + '%' }" :class="pwStrength.cls"></div>
              </div>
              <span class="pw-strength-label" :class="pwStrength.cls">{{ pwStrength.label }}</span>
            </div>
            <input class="neon-button" type="submit" value="Create Account" />
            <p class="signup-terms">By signing up you agree to our terms of service.</p>
          </div>

          <!-- OIDC -->
          <div v-if="oidcAvailable" class="password-entry">
            <div v-if="passwordAvailable" class="or">{{ $t("login.or") }}</div>
            <a :href="loginURL" class="neon-button neon-button--outline direct-login">
              {{ getLoginButtonText() }}
            </a>
          </div>
        </div>
      </transition>
    </form>

    <!-- Halloween Decorations (kept intact) -->
    <div v-if="eventTheme === 'halloween'" class="halloween-decorations">
      <svg class="halloween-cat" viewBox="0 0 200 200" xmlns="http://www.w3.org/2000/svg">
        <path d="M 30 160 Q 15 140 20 100 Q 22 80 28 70" stroke="#000" stroke-width="12" fill="none" stroke-linecap="round"/>
        <ellipse cx="70" cy="150" rx="45" ry="35" fill="#000"/>
        <ellipse cx="130" cy="145" rx="38" ry="40" fill="#000"/>
        <rect x="60" y="175" width="14" height="20" rx="3" fill="#000"/>
        <rect x="58" y="192" width="18" height="6" rx="3" fill="#000"/>
        <rect x="120" y="175" width="14" height="22" rx="3" fill="#000"/>
        <rect x="118" y="194" width="18" height="6" rx="3" fill="#000"/>
        <ellipse cx="145" cy="130" rx="22" ry="28" fill="#000"/>
        <ellipse cx="165" cy="110" rx="28" ry="32" fill="#000"/>
        <path d="M 175 85 L 190 65 L 180 95 Z" fill="#000"/>
        <path d="M 180 85 L 186 72 L 182 90 Z" fill="#1a1a1a"/>
        <ellipse class="cat-eye" cx="172" cy="105" rx="7" ry="11" fill="#ff8c00"/>
        <ellipse class="cat-eye" cx="172" cy="107" rx="2" ry="7" fill="#000"/>
        <path d="M 185 115 L 182 118 L 185 117 Z" fill="#ff8c00"/>
        <path d="M 185 117 Q 188 120 190 122" stroke="#1a1a1a" stroke-width="2" fill="none"/>
        <line x1="185" y1="110" x2="210" y2="105" stroke="#888" stroke-width="1.5"/>
        <line x1="185" y1="115" x2="210" y2="115" stroke="#888" stroke-width="1.5"/>
        <line x1="185" y1="120" x2="210" y2="123" stroke="#888" stroke-width="1.5"/>
      </svg>
      <svg class="halloween-skeleton" viewBox="0 0 200 300" xmlns="http://www.w3.org/2000/svg">
        <g class="skeleton-head">
          <ellipse cx="100" cy="45" rx="32" ry="38" fill="#f5f5f5"/>
          <rect x="82" y="65" width="36" height="20" rx="3" fill="#f5f5f5"/>
          <ellipse cx="88" cy="42" rx="10" ry="12" fill="#000"/>
          <ellipse cx="112" cy="42" rx="10" ry="12" fill="#000"/>
          <ellipse cx="88" cy="42" rx="5" ry="6" fill="#ff8c00" opacity="0.8"/>
          <ellipse cx="112" cy="42" rx="5" ry="6" fill="#ff8c00" opacity="0.8"/>
          <path d="M 100 52 L 94 62 L 106 62 Z" fill="#000"/>
          <rect x="85" y="72" width="6" height="10" rx="1" fill="#000"/>
          <rect x="94" y="72" width="6" height="10" rx="1" fill="#000"/>
          <rect x="103" y="72" width="6" height="10" rx="1" fill="#000"/>
          <rect x="112" y="72" width="6" height="10" rx="1" fill="#000"/>
        </g>
        <circle cx="100" cy="88" r="5" fill="#f5f5f5"/>
        <ellipse cx="100" cy="120" rx="35" ry="40" fill="#f5f5f5"/>
        <path d="M 75 105 Q 65 115 70 125" stroke="#000" stroke-width="3" fill="none"/>
        <path d="M 75 115 Q 65 125 70 135" stroke="#000" stroke-width="3" fill="none"/>
        <path d="M 75 125 Q 65 135 72 145" stroke="#000" stroke-width="3" fill="none"/>
        <path d="M 125 105 Q 135 115 130 125" stroke="#000" stroke-width="3" fill="none"/>
        <path d="M 125 115 Q 135 125 130 135" stroke="#000" stroke-width="3" fill="none"/>
        <path d="M 125 125 Q 135 135 128 145" stroke="#000" stroke-width="3" fill="none"/>
        <circle cx="100" cy="105" r="4" fill="#ddd"/>
        <circle cx="100" cy="115" r="4" fill="#ddd"/>
        <circle cx="100" cy="125" r="4" fill="#ddd"/>
        <circle cx="100" cy="135" r="4" fill="#ddd"/>
        <circle cx="100" cy="145" r="4" fill="#ddd"/>
        <ellipse cx="100" cy="165" rx="28" ry="14" fill="#f5f5f5"/>
        <circle cx="85" cy="165" r="6" fill="#000"/>
        <circle cx="115" cy="165" r="6" fill="#000"/>
        <rect x="60" y="95" width="8" height="38" rx="4" fill="#f5f5f5" transform="rotate(-20 64 95)"/>
        <circle cx="58" cy="130" r="6" fill="#f5f5f5"/>
        <rect x="52" y="130" width="8" height="32" rx="4" fill="#f5f5f5" transform="rotate(30 56 130)"/>
        <rect x="132" y="95" width="8" height="38" rx="4" fill="#f5f5f5" transform="rotate(20 136 95)"/>
        <circle cx="142" cy="130" r="6" fill="#f5f5f5"/>
        <rect x="140" y="130" width="8" height="32" rx="4" fill="#f5f5f5" transform="rotate(-30 144 130)"/>
        <rect x="83" y="178" width="9" height="55" rx="4" fill="#f5f5f5"/>
        <circle cx="87" cy="235" r="6" fill="#f5f5f5"/>
        <rect x="82" y="235" width="9" height="35" rx="4" fill="#f5f5f5"/>
        <ellipse cx="86" cy="273" rx="12" ry="6" fill="#f5f5f5"/>
        <rect x="108" y="178" width="9" height="55" rx="4" fill="#f5f5f5"/>
        <circle cx="112" cy="235" r="6" fill="#f5f5f5"/>
        <rect x="109" y="235" width="9" height="35" rx="4" fill="#f5f5f5"/>
        <ellipse cx="113" cy="273" rx="12" ry="6" fill="#f5f5f5"/>
      </svg>
    </div>
  </div>
  <prompts></prompts>
</template>

<script>
import router from "@/router";
import { mutations, state, getters } from "@/store";
import Prompts from "@/components/prompts/Prompts.vue";
import { authApi } from "@/api";
import { initAuth } from "@/utils/auth";
import { removeLeadingSlash } from "@/utils/url";
import { globalVars } from "@/utils/constants";
import Tooltip from "@/components/Tooltip.vue";
import LoadingSpinner from "@/components/LoadingSpinner.vue";

export default {
  name: "login",
  components: {
    Prompts,
    Tooltip,
    LoadingSpinner,
  },
  computed: {
    eventTheme: () => getters.eventTheme(),
    globalVars: () => globalVars,
    signup: () => globalVars.signup,
    oidcAvailable: () => globalVars.oidcAvailable,
    passwordAvailable: () => globalVars.passwordAvailable,
    name: () => globalVars.name || "FileBrowser Quantum",
    loginIconUrl: () => globalVars.loginIcon,
    loginName() {
      return this.name;
    },
    pwStrength() {
      const p = this.password;
      if (!p) return { pct: 0, cls: '', label: '' };
      let score = 0;
      if (p.length >= 8) score++;
      if (p.length >= 12) score++;
      if (/[A-Z]/.test(p)) score++;
      if (/[0-9]/.test(p)) score++;
      if (/[^A-Za-z0-9]/.test(p)) score++;
      if (score <= 1) return { pct: 20,  cls: 'pw-weak',   label: 'Weak' };
      if (score <= 2) return { pct: 45,  cls: 'pw-fair',   label: 'Fair' };
      if (score <= 3) return { pct: 70,  cls: 'pw-good',   label: 'Good' };
      return               { pct: 100, cls: 'pw-strong', label: 'Strong' };
    },
  },
  data: function () {
    return {
      createMode: false,
      error: "",
      username: "",
      email: "",
      password: "",
      recaptcha: globalVars.recaptcha,
      passwordConfirm: "",
      loginURL: globalVars.baseURL + "api/auth/oidc/login",
      inProgress: false,
    };
  },
  mounted() {
    let redirect = state.route.query.redirect;
    if (redirect) {
      redirect = removeLeadingSlash(redirect);
      redirect = globalVars.baseURL + redirect;
      this.loginURL += `?redirect=${encodeURIComponent(redirect)}`;
      if (!globalVars.passwordAvailable && globalVars.oidcAvailable) {
        window.location.href = this.loginURL;
        return;
      }
    }
    if (!globalVars.recaptcha) return;
    window.globalVars.recaptcha.ready(function () {
      window.globalVars.recaptcha.render("globalVars.recaptcha", {
        sitekey: globalVars.globalVars.recaptchaKey,
      });
    });
  },
  watch: {
    createMode() {
      this.error = '';
      this.password = '';
      this.passwordConfirm = '';
      this.email = '';
    },
  },
  methods: {
    getLoginButtonText() {
      return globalVars.oidcLoginButtonText || "OpenID Connect";
    },
    getLoginButtonValue() {
      if (globalVars.loginButtonText) {
        return globalVars.loginButtonText;
      }
      return this.$t("general.login");
    },
    beforeEnter(el) {
      el.style.height = '0';
      el.style.opacity = '0';
    },
    enter(el, done) {
      el.style.transition = '';
      el.style.height = '0';
      el.style.opacity = '0';
      void el.offsetHeight;
      el.style.transition = 'height 0.3s, opacity 0.3s';
      el.style.height = el.scrollHeight + 'px';
      el.style.opacity = '1';
      setTimeout(() => {
        el.style.height = 'auto';
        done();
      }, 300);
    },
    leave(el, done) {
      el.style.transition = 'height 0.3s, opacity 0.3s';
      el.style.height = el.scrollHeight + 'px';
      el.style.opacity = '1';
      void el.offsetHeight;
      el.style.height = '0';
      el.style.opacity = '0';
      setTimeout(done, 300);
    },
    showTooltip(event, text) {
      mutations.showTooltip({
        content: text,
        x: event.clientX,
        y: event.clientY,
      });
    },
    hideTooltip() {
      mutations.hideTooltip();
    },
    toggleMode() {
      this.createMode = !this.createMode;
      this.error = '';
      this.password = '';
      this.passwordConfirm = '';
      this.email = '';
    },
    async submit(event) {
      this.inProgress = true;
      event.preventDefault();
      event.stopPropagation();
      let redirect = state.route.query.redirect;
      if (redirect === "" || redirect === undefined || redirect === null) {
        redirect = "/dashboard";
      }

      let captcha = "";
      if (globalVars.recaptcha) {
        captcha = window.gglobalVars.recaptcha.getResponse();
        if (captcha === "") {
          this.error = this.$t("login.wrongCredentials");
          this.inProgress = false;
          return;
        }
      }

      if (this.createMode) {
        if (this.password !== this.passwordConfirm) {
          this.error = this.$t("login.passwordsDontMatch");
          this.inProgress = false;
          return;
        }
        if (!this.email || !this.email.includes('@')) {
          this.error = "Please enter a valid email address.";
          this.inProgress = false;
          return;
        }
        if (this.password.length < 6) {
          this.error = "Password must be at least 6 characters.";
          this.inProgress = false;
          return;
        }
      }
      try {
        if (this.createMode) {
          await authApi.signup(this.username, this.email, this.password);
        }
        await authApi.login(this.username, this.password, captcha);
        await initAuth();
        router.push({ path: redirect });
      } catch (e) {
        console.log(e);
        this.inProgress = false;
        if (e.message.includes("OTP authentication is enforced")) {
          mutations.showPrompt({
            name: "totp",
            pinned: true,
            props: {
              username: this.username,
              password: this.password,
              recaptcha: captcha,
              redirect: redirect,
            },
          });
        }
        if (e.message.includes("OTP is enforced, but user is not yet configured")) {
          mutations.showPrompt({
            name: "totp",
            pinned: true,
            props: {
              username: this.username,
              password: this.password,
              recaptcha: captcha,
              redirect: redirect,
              generate: true,
            },
          });
        } else if (e.message.includes("OTP code is required for user")) {
          mutations.showPrompt({
            name: "totp",
            pinned: true,
            props: {
              username: this.username,
              password: this.password,
              recaptcha: captcha,
              redirect: redirect,
              generate: false,
            },
          });
        } else if (e.message == 409) {
          this.error = this.$t("login.usernameTaken");
        } else if (e.message == 401) {
          this.error = this.$t("login.invalidCredentials");
        } else {
          this.error = e.message;
        }
      }
    },
  },
};
</script>

<style>

/* ═══════════════════════════════════════════════════════
   NEON GRID LOGIN — Design D
   ═══════════════════════════════════════════════════════ */

#login {
  position: fixed;
  top: 0;
  left: 0;
  width: 100%;
  height: 100%;
  background: #0a0e1a;
  overflow: hidden;
}

/* ── Animated perspective grid background ── */
.grid-bg {
  position: absolute;
  inset: 0;
  background-image:
    linear-gradient(rgba(0, 212, 255, 0.08) 1px, transparent 1px),
    linear-gradient(90deg, rgba(0, 212, 255, 0.08) 1px, transparent 1px);
  background-size: 40px 40px;
  transform: perspective(600px) rotateX(30deg) scale(2.5);
  transform-origin: 50% 100%;
  animation: gridScroll 8s linear infinite;
}

@keyframes gridScroll {
  from { background-position: 0 0; }
  to   { background-position: 0 -40px; }
}

/* Scan line */
.scan-line {
  position: absolute;
  left: 0;
  right: 0;
  height: 2px;
  background: linear-gradient(90deg, transparent, rgba(0, 212, 255, 0.6), transparent);
  animation: scanMove 4s linear infinite;
  pointer-events: none;
}

@keyframes scanMove {
  from { top: -2px; }
  to   { top: 100%; }
}

/* Corner glows */
.glow {
  position: absolute;
  border-radius: 50%;
  filter: blur(80px);
  pointer-events: none;
}

.glow-tl {
  width: 400px;
  height: 400px;
  top: -120px;
  left: -120px;
  background: radial-gradient(circle, rgba(99, 0, 255, 0.35) 0%, transparent 70%);
}

.glow-br {
  width: 400px;
  height: 400px;
  bottom: -120px;
  right: -120px;
  background: radial-gradient(circle, rgba(0, 212, 255, 0.3) 0%, transparent 70%);
}

/* ── Neon card ── */
.neon-card {
  position: fixed;
  top: 50%;
  left: 50%;
  transform: translate(-50%, -50%);
  width: 90%;
  max-width: 360px;
  padding: 2em 1.8em 1.8em;
  border-radius: 1em;
  background: rgba(10, 14, 26, 0.85);
  border: 1px solid rgba(0, 212, 255, 0.3);
  box-shadow:
    0 0 0 1px rgba(0, 212, 255, 0.1),
    0 0 30px rgba(0, 212, 255, 0.12),
    0 0 60px rgba(99, 0, 255, 0.08),
    inset 0 0 20px rgba(0, 212, 255, 0.04);
  backdrop-filter: blur(16px);
  -webkit-backdrop-filter: blur(16px);
  animation: cardAppear 0.5s cubic-bezier(0.16, 1, 0.3, 1) both;
}

@keyframes cardAppear {
  from { opacity: 0; transform: translate(-50%, -48%) scale(0.97); }
  to   { opacity: 1; transform: translate(-50%, -50%) scale(1); }
}

/* Neon top accent line */
.neon-card::before {
  content: '';
  position: absolute;
  top: 0;
  left: 10%;
  right: 10%;
  height: 2px;
  background: linear-gradient(90deg, transparent, #00d4ff, #6300ff, transparent);
  border-radius: 2px;
}

/* ── Brand ── */
.login-brand {
  display: flex;
  align-content: center;
  justify-content: center;
  align-items: center;
  padding: 0;
}

.brand-icon-wrap {
  width: 4em;
  height: 4em;
  border-radius: 50%;
  background: rgba(0, 212, 255, 0.1);
  border: 1px solid rgba(0, 212, 255, 0.3);
  display: flex;
  align-items: center;
  justify-content: center;
  box-shadow: 0 0 16px rgba(0, 212, 255, 0.2);
}

.login-icon {
  width: 2.4em;
  height: 2.4em;
  object-fit: contain;
  filter: drop-shadow(0 0 6px rgba(0, 212, 255, 0.6));
}

.brand-text {
  flex-direction: column;
  gap: 0.1em;
  padding-top: 0.6em !important;
  padding-bottom: 0.4em !important;
}

.brand-text h3 {
  margin: 0;
  font-size: 1.3em;
  font-weight: 700;
  letter-spacing: 0.06em;
  color: #e0f7ff;
  text-shadow: 0 0 12px rgba(0, 212, 255, 0.5);
}

.brand-sub {
  font-size: 0.72em;
  letter-spacing: 0.14em;
  text-transform: uppercase;
  color: rgba(0, 212, 255, 0.6);
}

/* ── Neon inputs ── */
.neon-input {
  display: block;
  width: 100%;
  box-sizing: border-box;
  padding: 0.7em 1em;
  margin-bottom: 0.65em;
  background: rgba(0, 212, 255, 0.05);
  border: 1px solid rgba(0, 212, 255, 0.2);
  border-radius: 0.5em;
  color: #e0f7ff;
  font-size: 0.95em;
  outline: none;
  transition: border-color 0.2s, box-shadow 0.2s;
}

.neon-input::placeholder {
  color: rgba(200, 240, 255, 0.35);
}

.neon-input:focus {
  border-color: rgba(0, 212, 255, 0.6);
  box-shadow: 0 0 0 3px rgba(0, 212, 255, 0.1), 0 0 12px rgba(0, 212, 255, 0.15);
}

/* ── Neon button ── */
.neon-button {
  display: block;
  width: 100%;
  box-sizing: border-box;
  padding: 0.75em;
  margin-top: 0.4em;
  background: linear-gradient(135deg, #00d4ff 0%, #6300ff 100%);
  border: none;
  border-radius: 0.5em;
  color: #fff;
  font-size: 0.95em;
  font-weight: 600;
  letter-spacing: 0.06em;
  text-transform: uppercase;
  cursor: pointer;
  text-align: center;
  text-decoration: none;
  transition: opacity 0.2s, box-shadow 0.2s, transform 0.15s;
  box-shadow: 0 0 18px rgba(0, 212, 255, 0.3), 0 0 40px rgba(99, 0, 255, 0.15);
}

.neon-button:hover {
  opacity: 0.92;
  box-shadow: 0 0 28px rgba(0, 212, 255, 0.45), 0 0 60px rgba(99, 0, 255, 0.25);
  transform: translateY(-1px);
}

.neon-button:active {
  transform: translateY(0);
  opacity: 1;
}

.neon-button--outline {
  background: transparent;
  border: 1px solid rgba(0, 212, 255, 0.5);
  color: #00d4ff;
  box-shadow: 0 0 10px rgba(0, 212, 255, 0.15);
}

.neon-button--outline:hover {
  background: rgba(0, 212, 255, 0.08);
  box-shadow: 0 0 20px rgba(0, 212, 255, 0.3);
}

/* ── Error banner ── */
.neon-error {
  display: flex;
  align-items: center;
  justify-content: center;
  gap: 0.5em;
  padding: 0.5em 1em;
  margin-bottom: 0.65em;
  background: rgba(244, 67, 54, 0.15);
  border: 1px solid rgba(244, 67, 54, 0.4);
  border-radius: 0.5em;
  color: #ff6b6b;
  font-size: 0.9em;
  animation: 0.2s opac forwards;
}

@keyframes opac {
  from { opacity: 0; }
  to   { opacity: 1; }
}

/* ── Misc ── */
.password-entry {
  padding: 0 !important;
  width: 100%;
}

.direct-login {
  display: flex !important;
  justify-content: center;
}

.login-spinner-wrapper {
  display: flex;
  align-items: center;
  justify-content: center;
  min-height: 100px;
}

.loginOptions {
  text-align: center;
  display: flex;
  align-content: center;
  align-items: center;
  justify-content: center;
  overflow: hidden;
  flex-direction: column;
}

.login-options-enter-active,
.login-options-leave-active {
  transition: height 0.3s ease, opacity 0.3s ease;
}

.login-options-enter-from,
.login-options-leave-to {
  height: 0;
  opacity: 0;
}

.or {
  margin: 0.5em 4em;
  position: relative;
  line-height: 2.5em;
  text-align: center;
  color: rgba(200, 240, 255, 0.4);
  font-size: 0.85em;
}

.or::before, .or::after {
  position: absolute;
  width: 2em;
  height: 1px;
  top: 1.25em;
  background-color: rgba(0, 212, 255, 0.25);
  content: "";
}

.or::before { left: 0; }
.or::after  { right: 0; }

#login p {
  cursor: pointer;
  text-align: right;
  color: #00d4ff;
  text-transform: lowercase;
  font-weight: 500;
  font-size: 0.85rem;
  margin: 0.5rem 0 0;
}

#login.recaptcha .neon-card {
  min-width: 304px;
}

/* Tooltip icon */
.tooltip-info-icon {
  font-size: 1em;
  cursor: help;
}

/* ── Auth tabs (Sign In / Sign Up) ── */
.auth-tabs {
  display: flex;
  border-radius: 0.5em;
  background: rgba(0, 212, 255, 0.05);
  border: 1px solid rgba(0, 212, 255, 0.15);
  padding: 3px;
  margin-bottom: 1.1em;
  gap: 3px;
}

.auth-tab {
  flex: 1;
  padding: 0.45em 0;
  border: none;
  background: transparent;
  color: rgba(200, 240, 255, 0.5);
  font-size: 0.88em;
  font-weight: 600;
  letter-spacing: 0.04em;
  border-radius: 0.35em;
  cursor: pointer;
  transition: background 0.2s, color 0.2s;
}

.auth-tab:hover {
  color: rgba(200, 240, 255, 0.8);
  box-shadow: none !important;
  transform: none !important;
}

.auth-tab.active {
  background: linear-gradient(135deg, rgba(0, 212, 255, 0.25), rgba(99, 0, 255, 0.25));
  color: #e0f7ff;
  box-shadow: none !important;
  transform: none !important;
}

/* ── Input with icon ── */
.neon-input-group {
  position: relative;
  margin-bottom: 0.65em;
}

.neon-input-icon {
  position: absolute;
  left: 0.7em;
  top: 50%;
  transform: translateY(-50%);
  font-size: 1em;
  color: rgba(0, 212, 255, 0.5);
  pointer-events: none;
  user-select: none;
}

.neon-input--icon {
  padding-left: 2.4em !important;
  margin-bottom: 0 !important;
}

/* ── Password strength ── */
.pw-strength {
  display: flex;
  align-items: center;
  gap: 0.6em;
  margin-bottom: 0.65em;
}

.pw-strength-bar {
  flex: 1;
  height: 3px;
  border-radius: 99px;
  background: rgba(255,255,255,0.08);
  overflow: hidden;
}

.pw-strength-fill {
  height: 100%;
  border-radius: 99px;
  transition: width 0.3s ease;
}

.pw-weak   .pw-strength-fill, .pw-weak   { color: #ff6b6b; background: #ff6b6b; }
.pw-fair   .pw-strength-fill, .pw-fair   { color: #ffa94d; background: #ffa94d; }
.pw-good   .pw-strength-fill, .pw-good   { color: #69db7c; background: #69db7c; }
.pw-strong .pw-strength-fill, .pw-strong { color: #00d4ff; background: #00d4ff; }

.pw-strength-label {
  font-size: 0.72em;
  font-weight: 600;
  letter-spacing: 0.05em;
  white-space: nowrap;
}

/* ── Terms note ── */
.signup-terms {
  font-size: 0.7em;
  color: rgba(200, 240, 255, 0.3);
  text-align: center;
  margin-top: 0.6em;
  cursor: default !important;
}

</style>
