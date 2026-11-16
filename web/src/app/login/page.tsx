'use client';

import { useState, useEffect } from 'react';
import { useRouter } from 'next/navigation';
import Link from 'next/link';
import { apiFetch, setSession, getStoredToken, getStoredUser, AuthResponse } from '@/lib/api';
import { CanonicalRole } from '@/lib/types';
import {
  Truck,
  Lock,
  User,
  Eye,
  EyeOff,
  Globe,
  HelpCircle,
  CheckCircle2,
  AlertCircle,
  Building,
  TrendingUp,
  Warehouse,
  ShieldCheck,
  ArrowRight
} from 'lucide-react';

export default function LoginPage() {
  const router = useRouter();

  const [username, setUsername] = useState('owner');
  const [password, setPassword] = useState('RouteFlow@2026!');
  const [showPassword, setShowPassword] = useState(false);
  const [loading, setLoading] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [lang, setLang] = useState<'en' | 'hi'>('en');

  // Check if already authenticated
  useEffect(() => {
    const token = getStoredToken();
    const user = getStoredUser();
    if (token && user) {
      router.replace('/dashboard');
    }
  }, [router]);

  const toggleLanguage = () => {
    setLang((prev) => (prev === 'en' ? 'hi' : 'en'));
  };

  const mapRoleToCanonical = (backendRole: string): CanonicalRole => {
    const r = (backendRole || '').toUpperCase();
    if (r.includes('WAREHOUSE')) return 'WAREHOUSE';
    if (r.includes('SALES')) return 'SALES';
    if (r.includes('DELIVERY')) return 'DELIVERY';
    if (r.includes('ADMIN')) return 'ADMIN';
    return 'OWNER';
  };

  const handleLogin = async (e: React.FormEvent) => {
    e.preventDefault();
    setLoading(true);
    setError(null);

    try {
      const res = await apiFetch<AuthResponse>('/auth/login', {
        method: 'POST',
        body: JSON.stringify({
          username: username.trim(),
          password: password,
          device_id: 'web_console_browser',
        }),
      });

      if (!res.user || !res.user.role) {
        throw new Error('Invalid user profile received from server.');
      }

      setSession(res);

      const canonical = mapRoleToCanonical(res.user.role);
      if (typeof window !== 'undefined') {
        localStorage.setItem('rf_active_role', canonical);
      }

      router.replace('/dashboard');
    } catch (err: any) {
      setError(err.message || 'Login failed. Please check your credentials.');
    } finally {
      setLoading(false);
    }
  };

  const quickFill = (u: string, p: string) => {
    setUsername(u);
    setPassword(p);
    setError(null);
  };

  const isHindi = lang === 'hi';

  return (
    <div className="min-h-screen bg-[#F8FAFC] flex flex-col justify-between text-slate-900 font-sans">
      {/* Top Bar with Language Toggle */}
      <header className="w-full max-w-5xl mx-auto px-4 sm:px-6 py-4 sm:py-5 flex items-center justify-between">
        <div className="flex items-center gap-2.5">
          <div className="w-9 h-9 rounded-xl bg-blue-600 flex items-center justify-center text-white shadow-xs">
            <Truck className="w-5 h-5" />
          </div>
          <div>
            <div className="flex items-center gap-1.5">
              <span className="font-black text-base sm:text-lg tracking-tight text-slate-900">RouteFlow</span>
              <span className="text-[10px] font-bold px-2 py-0.5 rounded-full bg-blue-50 text-blue-700 border border-blue-200">
                FMCG OS
              </span>
            </div>
            <span className="text-[10px] text-slate-500 font-medium hidden sm:block">
              B2B Wholesale & Operations Console
            </span>
          </div>
        </div>

        <button
          onClick={toggleLanguage}
          type="button"
          className="flex items-center gap-1.5 px-3 py-1.5 rounded-xl border border-slate-200 bg-white text-xs font-bold text-slate-700 hover:bg-slate-50 transition cursor-pointer shadow-2xs"
        >
          <Globe className="w-3.5 h-3.5 text-slate-500" />
          <span>{isHindi ? 'English' : 'हिन्दी'}</span>
        </button>
      </header>

      {/* Main Login Card */}
      <main className="w-full max-w-md mx-auto px-4 py-4 sm:py-6">
        <div className="bg-white rounded-3xl border border-slate-200 shadow-xl p-6 sm:p-8 space-y-6">
          <div>
            <span className="inline-block text-[10px] font-extrabold uppercase tracking-wider px-2 py-0.5 rounded-full bg-blue-100 text-blue-800 mb-2">
              Authentication Portal
            </span>
            <h1 className="text-xl sm:text-2xl font-black text-slate-900 tracking-tight">
              {isHindi ? 'खाते में साइन इन करें' : 'Sign in to RouteFlow'}
            </h1>
            <p className="text-xs text-slate-500 mt-1">
              {isHindi
                ? 'अपने वितरक खाते का यूजरनेम व पासवर्ड दर्ज करें'
                : 'Enter your distributor credentials to access your console'}
            </p>
          </div>

          {error && (
            <div className="p-3.5 bg-rose-50 border border-rose-200 rounded-2xl text-rose-800 text-xs font-semibold flex items-start gap-2 animate-in fade-in">
              <AlertCircle className="w-4 h-4 shrink-0 mt-0.5 text-rose-600" />
              <span>{error}</span>
            </div>
          )}

          <form onSubmit={handleLogin} className="space-y-4">
            <div>
              <label className="block text-xs font-bold text-slate-700 mb-1.5">
                {isHindi ? 'उपयोगकर्ता नाम / यूजर आईडी' : 'Username or Employee ID'}
              </label>
              <div className="relative">
                <div className="absolute inset-y-0 left-0 pl-3.5 flex items-center pointer-events-none text-slate-400">
                  <User className="w-4 h-4" />
                </div>
                <input
                  type="text"
                  required
                  value={username}
                  onChange={(e) => setUsername(e.target.value)}
                  className="w-full pl-10 pr-3 py-2.5 text-xs font-semibold bg-slate-50 border border-slate-200 rounded-xl text-slate-900 placeholder-slate-400 focus:bg-white focus:outline-none focus:border-blue-600 focus:ring-1 focus:ring-blue-600 transition"
                  placeholder="e.g. owner or sales1"
                />
              </div>
            </div>

            <div>
              <label className="block text-xs font-bold text-slate-700 mb-1.5">
                {isHindi ? 'पासवर्ड' : 'Password'}
              </label>
              <div className="relative">
                <div className="absolute inset-y-0 left-0 pl-3.5 flex items-center pointer-events-none text-slate-400">
                  <Lock className="w-4 h-4" />
                </div>
                <input
                  type={showPassword ? 'text' : 'password'}
                  required
                  value={password}
                  onChange={(e) => setPassword(e.target.value)}
                  className="w-full pl-10 pr-10 py-2.5 text-xs font-semibold bg-slate-50 border border-slate-200 rounded-xl text-slate-900 placeholder-slate-400 focus:bg-white focus:outline-none focus:border-blue-600 focus:ring-1 focus:ring-blue-600 transition"
                  placeholder="••••••••"
                />
                <button
                  type="button"
                  onClick={() => setShowPassword(!showPassword)}
                  className="absolute inset-y-0 right-0 pr-3.5 flex items-center text-slate-400 hover:text-slate-600 cursor-pointer"
                >
                  {showPassword ? <EyeOff className="w-4 h-4" /> : <Eye className="w-4 h-4" />}
                </button>
              </div>
            </div>

            <button
              type="submit"
              disabled={loading}
              className="w-full py-3 px-4 bg-blue-600 hover:bg-blue-700 disabled:bg-slate-300 text-white text-xs font-bold rounded-xl transition shadow-sm flex items-center justify-center gap-2 cursor-pointer mt-2"
            >
              {loading ? (
                <div className="flex items-center gap-2">
                  <div className="w-4 h-4 border-2 border-white border-t-transparent rounded-full animate-spin"></div>
                  <span>{isHindi ? 'प्रमाणीकरण हो रहा है…' : 'Authenticating…'}</span>
                </div>
              ) : (
                <div className="flex items-center gap-1.5">
                  <span>{isHindi ? 'साइन इन करें' : 'Sign In to Console'}</span>
                  <ArrowRight className="w-3.5 h-3.5" />
                </div>
              )}
            </button>
          </form>

          {/* Quick-fill Roles for Testing / Live Demo */}
          <div className="pt-4 border-t border-slate-100 space-y-2.5">
            <div className="flex items-center justify-between">
              <span className="text-[11px] font-bold text-slate-500 uppercase tracking-wider">
                {isHindi ? 'त्वरित डेमो खाते:' : 'Demo Role Quick-Fill:'}
              </span>
              <span className="text-[10px] text-slate-400 font-mono">Password: RouteFlow@2026!</span>
            </div>

            <div className="grid grid-cols-2 gap-2 text-xs">
              <button
                type="button"
                onClick={() => quickFill('owner', 'RouteFlow@2026!')}
                className="p-2.5 rounded-xl border border-slate-200 bg-slate-50 hover:bg-purple-50 hover:border-purple-200 text-left transition font-semibold text-slate-700 flex items-center gap-2 cursor-pointer"
              >
                <Building className="w-4 h-4 text-purple-600 shrink-0" />
                <div>
                  <span className="font-bold text-slate-900 block text-[11px]">Owner</span>
                  <span className="text-[10px] text-slate-400">username: owner</span>
                </div>
              </button>

              <button
                type="button"
                onClick={() => quickFill('sales', 'RouteFlow@2026!')}
                className="p-2.5 rounded-xl border border-slate-200 bg-slate-50 hover:bg-rose-50 hover:border-rose-200 text-left transition font-semibold text-slate-700 flex items-center gap-2 cursor-pointer"
              >
                <TrendingUp className="w-4 h-4 text-rose-600 shrink-0" />
                <div>
                  <span className="font-bold text-slate-900 block text-[11px]">Sales Rep</span>
                  <span className="text-[10px] text-slate-400">username: sales</span>
                </div>
              </button>

              <button
                type="button"
                onClick={() => quickFill('warehouse', 'RouteFlow@2026!')}
                className="p-2.5 rounded-xl border border-slate-200 bg-slate-50 hover:bg-blue-50 hover:border-blue-200 text-left transition font-semibold text-slate-700 flex items-center gap-2 cursor-pointer"
              >
                <Warehouse className="w-4 h-4 text-blue-600 shrink-0" />
                <div>
                  <span className="font-bold text-slate-900 block text-[11px]">Warehouse</span>
                  <span className="text-[10px] text-slate-400">username: warehouse</span>
                </div>
              </button>

              <button
                type="button"
                onClick={() => quickFill('delivery', 'RouteFlow@2026!')}
                className="p-2.5 rounded-xl border border-slate-200 bg-slate-50 hover:bg-emerald-50 hover:border-emerald-200 text-left transition font-semibold text-slate-700 flex items-center gap-2 cursor-pointer"
              >
                <Truck className="w-4 h-4 text-emerald-600 shrink-0" />
                <div>
                  <span className="font-bold text-slate-900 block text-[11px]">Delivery Van</span>
                  <span className="text-[10px] text-slate-400">username: delivery</span>
                </div>
              </button>

              <button
                type="button"
                onClick={() => quickFill('admin', 'RouteFlow@2026!')}
                className="col-span-2 p-2 rounded-xl border border-slate-200 bg-slate-50 hover:bg-indigo-50 hover:border-indigo-200 text-left transition font-semibold text-slate-700 flex items-center gap-2 cursor-pointer"
              >
                <ShieldCheck className="w-4 h-4 text-indigo-600 shrink-0" />
                <div>
                  <span className="font-bold text-slate-900 block text-[11px]">Admin & Team Lead</span>
                  <span className="text-[10px] text-slate-400">username: admin</span>
                </div>
              </button>
            </div>
          </div>
        </div>

        {/* Support Notice */}
        <div className="text-center mt-5">
          <p className="text-xs text-slate-500 flex items-center justify-center gap-1.5">
            <ShieldCheck className="w-3.5 h-3.5 text-emerald-600" />
            <span>
              {isHindi
                ? 'सुरक्षित क्लाउडफ्लेयर D1 टोकन प्रमाणीकरण'
                : 'Secured with Cloudflare D1 JWT Sessions & Role RBAC'}
            </span>
          </p>
        </div>
      </main>

      {/* Footer */}
      <footer className="w-full max-w-5xl mx-auto px-4 sm:px-6 py-4 flex items-center justify-between text-xs text-slate-400">
        <div className="flex items-center gap-2">
          <span className="w-2 h-2 rounded-full bg-emerald-500 animate-pulse"></span>
          <span>Cloudflare Edge Connected</span>
        </div>
        <Link href="/privacy" className="hover:text-slate-600 transition">
          Privacy Policy
        </Link>
      </footer>
    </div>
  );
}
