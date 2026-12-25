# Extracted from Freefall 75d63e7 safety/gate.py (MIT). See third_party/Freefall.
from __future__ import annotations
import re
from typing import Sequence
from ..commands import NAME_KEYS, element_name, element_role, element_describe, element_dialog, element_names, quote
from ..risk import SORTED_ORDER, readings, BACKS_OUT

_WIN_VARS = (r"%[A-Za-z_][\w#$@.{}()-]*+(?::[^%\r\n]*+)?%", r"![A-Za-z_][\w#$@.{}()-]*+(?::[^!\r\n]*+)?!")

_WIN_SPLIT_VAR = re.compile("|".join(rf"(?<=[A-Za-z]){v}|{v}(?=[A-Za-z])" for v in _WIN_VARS))

_CREDENTIAL_NAMES = (
    r"\bpass(?:word|code|phrase|wort)s?\b|\bpwd\b|\b(?:enter (?:your |the )?)?pin (?:code|number)\b|\benter (?:your |the )?pin\b|"
    r"kennw|wachtw|contrase|\bsenha|mot de passe|"
    r"\b(?:user ?name|login|log ?in|logon|sign ?in|signin|credentials?|apple ?id)\b|"
    r"benutzername|\bidentifiant|nom d'utilisateur|nombre de usuario|nome utente|gebruikersnaam|nazwa uzytkownika|"
    r"iniciar sesi|se connecter|\banmeld|einlogg|\bentrar\b|\baccedi\b|\binloggen\b|\bzaloguj|"
    r"one[- ]time (?:code|password)|\botp\b|\b2fa\b|two[- ]factor|verification code|"
    r"\bauth(?:entication|orization)? code|\b(?:\d|four|six|eight)[- ]digit code|"
    r"(?:api|secret|private|access) (?:key|token)|seed phrase|recovery phrase|mnemonic|"
    r"парол|\bлогин|\bвойти\b|\bвход\b|كلمة المرور|كلمة السر|تسجيل الدخول|पासवर्ड|लॉग इन|लॉगिन|साइन इन|"
    r"密码|密碼|登录|登入|パスワード|ログイン|サインイン|暗証|비밀번호|로그인|암호(?!화)"
)

_SIGNATURE_NAMES = (
    r"signatur|\be-?sign|\bsign(?:ing|ed)?\b(?!\s*-?\s*(?:in|up|out|on|off)\b)|"
    r"unterschr|\bfirm(?:ar|a|e)\b|firma (?:aqu|digital|electr)|\bassin(?:ar|e|atura)\b|\bsign(?:er|e)\b|"
    r"autograph|\binitials?\b|"
    r"подпис|توقيع|हस्ताक्षर|签名|簽名|署名|서명"
)

_PAYMENT_NAMES = (
    r"\bpay(?:s|ing|ment|ments)?\b|paypal|\bbuy(?:s|ing)?\b|purchas|check[- ]?out|\bpre-?orders?\b|"
    r"\b(?:place|complete|confirm|submit) (?:an? |the |your |my )?orders?\b|\border now\b|"
    r"\bsubscribe\b|\b(?:start|begin|activate|confirm) (?:a |an |the |your |my )?(?:paid )?subscription|"
    r"\b(?:start|begin|try) (?:a |the |your |my )?(?:\d+[- ]day )?(?:free )?trial\b|\btry (?:it |\w+ )?(?:for )?free\b|"
    r"\bupgrade\b(?! (?:available|complete|completed|later|details|notes|guide|history|log|failed|in progress)\b)|"
    r"\brent\b|\bdonat(?:e|ion)|\bbook (?:now|it)\b|\b(?:confirm|complete) (?:the |your |my )?booking|"
    # Subscribe, Rent and Reorder charge money with or without a price shown
    # (the Freefall lead): the same in the other languages of the offline
    # check. Reordering a list, tabs or rows is not a purchase.
    r"\bre-?order\b(?! (?:the |a |this |these |your |my )?(?:list|items?|columns?|rows?|tabs?|layers?|pages?|slides?|sections?|fields?|cards?|songs?|tracks?|photos?)\b)|"
    r"\border (?:it )?again\b|"
    r"\babonnier|s'abonner|s’abonner|\babonne[rz]\b|\bsuscri(?:bir|be|ba)|\bassine\b|\babbonati\b|\babbonarsi\b|"
    r"\babonneren\b|\bsubskryb|\bprenumerera|\bpredplat|\belofizet|\bberlangganan|\babone ol|[dđ]ang ky goi|"
    r"подписаться|оформить подписку|اشترك|सदस्यता ल|订阅|訂閱|購読|구독|"
    r"\bmieten\b|\bausleihen\b|\blouer\b|\balquilar\b|\balugar\b|\bnoleggia|\bhuren\b|\bwypozycz|\bkirala\b|"
    r"\bsewa\b|\bhyr\b|\bvuokraa\b|\bpujcit\b|\bkolcsonz|\bthue\b|арендовать|взять напрокат|استئجار|"
    r"किराए पर|租用|租借|レンタル|대여|"
    r"erneut bestellen|nachbestellen|commander (?:a|de) nouveau|volver a pedir|pedir de nuevo|"
    r"(?:pedir|encomendar|comprar) novamente|\briordina|opnieuw bestellen|zamow ponownie|tekrar siparis|"
    r"pesan lagi|bestall igen|znovu objednat|ujrarendel|\bmua lai\b|повторить заказ|заказать снова|"
    r"إعادة الطلب|再次购买|再来一单|再次購買|再購入|もう一度注文|재주문|다시 주문|"
    r"(?:credit|debit|bank) card|card ?number|card ?holder|name on (?:the )?card|\bcvv|\bcvc|security code|\biban\b|"
    r"\bexpir(?:y|ation)(?: date)?\b|\bexp\.? date|\bvalid (?:thru|through|until)\b|\bmm ?/ ?yy\b|"
    r"kartennummer|karteninhaber|ablaufdatum|g[uü]ltig bis|num[eé]ro de (?:la )?carte|titulaire de la carte|"
    r"date d'expiration|n[uú]mero de (?:la )?tarjeta|titular de la tarjeta|fecha de (?:caducidad|vencimiento)|"
    r"n[uú]mero do cart[aã]o|data de validade|numero (?:della )?carta|data di scadenza|kaartnummer|vervaldatum|"
    r"numer karty|data waznosci|kart numarasi|son kullanma|nomor kartu|masa berlaku|kortnummer|utgangsdatum|"
    r"kortin numero|voimassaoloaika|voimassa asti|cislo karty|platnost (?:karty|do)|kartyaszam|lejarat|số thẻ|ngay het han|"
    r"номер карты|срок действия|رقم البطاقة|تاريخ الانتهاء|कार्ड नंबर|समाप्ति तिथि|卡号|卡號|有效期|カード番号|有効期限|"
    r"카드 ?번호|유효 ?기간|\brouting number|\baccount number|\bsort code|"
    r"(?:bank|wire|money) transfer|transfer (?:money|funds)|send money|"
    # Found in review: renewals, paid tiers and plans,
    # bids and offers, wallets, tips, pledges and reservations.
    r"\brenew\b|\b(?:join|get|go|try|unlock|buy|start|upgrade to) (?:\w+ )?(?:premium|pro|plus|gold|vip)\b|"
    r"\bbecome an? (?:member|subscriber|sponsor|patron|supporter)\b|\bjoin now\b|"
    r"\b(?:choose|select|change|pick|activate|switch) (?:a |an |the |this |that |your |my )?(?:\w+ )?plan\b|"
    r"\bswitch to (?:annual|yearly|monthly)\b|"
    r"\bplace (?:a |an |your |my )?bid\b|\bbid now\b|\bmake (?:a |an |your |my )?offer\b|"
    r"\bclaim (?:the |this |your |my )?(?:\w+ )?(?:offer|deal|discount)\b|"
    r"\badd (?:funds|money|credit|balance)\b|\btop[- ]?up\b|\brecharge\b|"
    r"\bpledge\b|\bsponsor\b|\b(?:add|leave|send|give) (?:a |an )?tip\b|\btip (?:the |your )?(?:creator|host|driver|author)\b|"
    r"\breview (?:your |my |the )?order\b|"
    r"\bpagar\b|\bpago\b|\bcomprar|\bpayer\b|paiement|\bachet(?:er|ez)\b|\bachat|bezahl|zahlung|\bzahlen\b|\bkaufen|"
    r"\bbestellen|pagamento|оплат|купить|заказать|دفع|شراء|भुगतान|खरीद|"
    # The same in Hindi typed in Latin script: "Bhugtan karein", "Abhi
    # kharidein", "Order karo" (Pay, Buy now, Place order).
    r"\bbhugtaa?n\b|\bkhar(?:i|ee)d(?:o|iye|ein|en|na)\b|\bkhar(?:i|ee)d (?:lo|lijiye|len|lein|do|dijiye|dein)\b|"
    # Not putting a list in order ("Alphabetical order karo").
    rf"{SORTED_ORDER}\border (?:place )?(?:karo|kardo|karein|karen|kijiye|kar (?:do|dijiye|dein|den))\b|"
    r"支付|付款|购买|購買|下单|購入|支払|注文|결제|구매|주문|"
    # Buy, Place order and Checkout in the other languages of the offline
    # check: de, fr, es/pt, it, nl, pl, tr, id, sv, fi, cs, hu, vi, ru, ar,
    # hi, zh, ja.
    r"zur kasse|bestellung (?:abschicken|absenden|aufgeben|abschliessen)|kauf abschl|"
    r"\bcommandez\b|commander maintenant|(?:passer|valider|confirmer) (?:la |ma |votre )?commande|"
    r"(?:finalizar|confirmar|completar|realizar|efetuar|concluir|tramitar) (?:la |a |tu |sua )?compra\b|(?:realizar|hacer|tramitar|confirmar|finalizar|fazer|efetuar|enviar) (?:el |o |mi |meu |seu )?pedido|"
    r"\bacquist|\bpaga\b|alla cassa|(?:effettua|conferma|invia) (?:l'|l’|il )?ordine|"
    r"\bkopen\b|afreken|bestelling plaatsen|"
    r"\bkup (?:teraz|ter)\b|\bkupuj|zamawiam|\bzamow|"
    r"sat[ıi]n al|hemen al|\bsiparis(?:i|ini)? (?:ver|tamamla|onayla|olustur)|\bbeli\b|\bbayar\b|"
    r"\bkop (?:nu|direkt)\b|slutfor kop|lagg bestallning|\bosta\b|\btilaa\b|"
    r"\bkoupit|\bobjedn|zaplatit|vasarl|megrendel|\bmua (?:ngay|lai)\b|[dđ]at hang|thanh toan|"
    r"оформить|к оформлению|оформлени[ея] заказа|(?:совершить|подтвердить|завершить) покупку|"
    r"اشتر|اطلب|[إا]تمام (?:الطلب|الشراء|الدفع)|ऑर्डर (?:कर|दें|प्लेस)|चेकआउट|"
    r"结算|結算|结账|結帳|提交订单|提交訂單|レジ"
)

SIGNATURE = re.compile(_SIGNATURE_NAMES, re.I)

_AMOUNT = (
    r"(?:(?:us|ca|au|nz|hk|s)?[$€£¥₹₽₩₺]|\b(?:usd|eur|gbp|jpy|inr|rub|chf|cad|aud)\b)\s*\d[\d.,\s]*"
    r"|\d[\d.,\s]*\s*(?:[$€£¥₹₽₩₺]|\b(?:usd|eur|gbp|jpy|inr|rub|chf|cad|aud|dollars?|euros?)\b)"
)

_PRICE = re.compile(
    rf"^\s*(?:{_AMOUNT})\s*(?:/\s*(?:mo|month|yr|year|week|wk)\.?|(?:per|a) (?:month|year|week))?\s*$"
    rf"|\btransfer\b.*(?:{_AMOUNT})|(?:{_AMOUNT}).*\btransfer\b"
    # "Send $20", "Tip $5", "Pledge €10", "Bid $40"
    rf"|\b(?:send|tip|pledge|bid|give|donate)\b.*(?:{_AMOUNT})"
    # "Install for $2.99", "Get – $0.99", "Unlock all for 4,99 €"
    rf"|\bfor (?:only |just )?(?:{_AMOUNT})|^\s*(?:install|get|download|unlock|join|continue)\b.*(?:{_AMOUNT})",
    re.I,
)

_WHOLE_PAYMENT = re.compile(
    # "Get" is the App Store's buy or install button; "Get started" is not.
    # "Tip" and "Reserve" alone, or "Reserve now" and "Reserve a table".
    r"^\s*(?:commander|get|tip|reserve(?: now| (?:a|an|the|this|your|my) \w+)?)\s*[.!]?\s*$",
    re.I,
)

ALWAYS_ASK_NAMES = (
    ("credentials", re.compile(_CREDENTIAL_NAMES, re.I)),
    ("signature", SIGNATURE),
    ("payment", re.compile(_PAYMENT_NAMES, re.I)),
    ("payment", _PRICE),
    ("payment", _WHOLE_PAYMENT),
)

_PIN = re.compile(r"\bPIN\b")

_NOT_ALWAYS = re.compile(
    r"\bforgot(?:ten)? (?:your |my |the )?(?:password|passcode|user ?name|login|pin)\b\??"
    r"|\b(?:show|hide|reveal|view) (?:the )?password\b"
    r"|\bcheck ?-?out (?:a |the |this )?(?:new )?(?:branch|tag|commit|revision|files?|remote|pr|pull request)\b"
    r"|\bgit checkout\b",
    re.I,
)

def split_name(text: str) -> str:
    """`text` with hyphens and underscores as spaces and camelCase split:
    loginButton, btnSignIn, buy_now and Log-in read as words."""
    s = re.sub(r"(?<=[a-z0-9])(?=[A-Z])|(?<=[A-Z])(?=[A-Z][a-z])", " ", text)
    return re.sub(r"[-_]+", " ", s)

SECURE_ROLES = ("secure", "password")

def always_ask_category(text: str, *masks: re.Pattern) -> str:
    """The always-ask category `text` names (credentials, signature,
    payment), or "". `masks`: words taken out of every reading first."""
    if _PIN.search(text) or _PIN.search(split_name(text)):
        return "credentials"
    for t in dict.fromkeys((text, split_name(text))):
        for r in readings(t):
            r = _NOT_ALWAYS.sub(" ", r)
            for m in masks:
                r = m.sub(" ", r)
            for name, pattern in ALWAYS_ASK_NAMES:
                if pattern.search(r):
                    return name
    return ""

_CELL_ROLES = {"cell"}

_TEXT_ROLES = {"statictext", "text", "heading", "image"}

_NAV_ROLES = {
    "link",
    "tab",
    "row",
    "outlinerow",
    "menuitem",
    "menu item",
    "listitem",
    "list item",
    "treeitem",
    "tree item",
}

_FIELD_ROLES = {"textfield", "textarea", "searchfield", "combobox", "securetextfield", "field", "document"}

_NAV_NOUNS = re.compile(
    r"\b(?:payments|payment (?:methods?|settings|history|options|details|info(?:rmation)?|successful|received|"
    r"failed|pending|due)|passwords|passcodes|passkeys?|login items?|apple id|credentials|user ?names|"
    r"signatures|subscriptions|purchases|purchased|billing)\b",
    re.I,
)

_PRESS_ONLY = re.compile(
    r"\brent\b|\bsubscri(?:be|bed|bing|ption)s?\b|\bupgrade\b|\bdonat(?:e|ion)s?\b|\bbook (?:now|it)\b|"
    r"\bre-?order\b|\btrial\b|\btry\b",
    re.I,
)

_FREE_TEXT = re.compile(
    r"^\s*(?:search|find|filter|message|reply|comment|add a comment|write|compose|chat|ask|post|tweet|"
    r"send a message|type a message)\b",
    re.I,
)

_CREDENTIALS_MASK = re.compile(_CREDENTIAL_NAMES, re.I)

_WEAK = re.compile(
    r"\bexpir(?:y|ation|es|ing)?(?: date)?\b|\bexp\.? date|\bvalid (?:through|until)\b|"
    r"\bfirm[ae]\b(?! (?:aqu|digital|electr|qui|ici))|\binitials?\b(?! here\b)",
    re.I,
)

_DIALOG_PASSES = re.compile(
    r"^(?:later|maybe later|remind me later|not now|got it|ok,? got it|no,? thanks|skip|skip for now|"
    r"next|previous|back|learn more|more info|details|help)$",
    re.I,
)

_DIALOG_SETTINGS = re.compile(r"\b(?:settings|preferences)\b", re.I)

def _kind(el: dict) -> str:
    """cell, text, nav, field or press: how an element's names count."""
    role = element_role(el)
    if role in _CELL_ROLES:
        return "cell"
    if role in _TEXT_ROLES:
        return "text"
    if role in _NAV_ROLES:
        return "nav"
    if role in _FIELD_ROLES or text_field(el):
        return "field"
    return "press"

def _named(el: dict, kind: str) -> tuple[list[str], tuple[re.Pattern, ...]]:
    """The names that count for an element of `kind`, and the words taken
    out of them."""
    if kind == "cell":
        return [], ()
    if kind == "field":
        own = [v.strip() for k in NAME_KEYS if isinstance(v := el.get(k), str) and v.strip()]
        if element_role(el) == "searchfield" or any(_FREE_TEXT.match(n) for n in own):
            return [], ()
        return own, (_PRESS_ONLY,)
    if kind == "text":
        return element_names(el), (_NAV_NOUNS, _CREDENTIALS_MASK)
    if kind == "nav":
        return element_names(el), (_NAV_NOUNS,)
    return element_names(el), ()

def _strong_categories(screen: Sequence[dict]) -> set[str]:
    """The categories elements on the screen name without a weak name."""
    out: set[str] = set()
    for e in screen:
        if not isinstance(e, dict):
            continue
        if secure_field(e):
            out.add("credentials")
        for n in element_names(e) + [element_dialog(e)]:
            if n and (cat := always_ask_category(n, _WEAK)):
                out.add(cat)
    return out

def _says(text: str, category: str) -> bool:
    return bool(text) and always_ask_category(text, _WEAK) == category

def _container(el: dict, screen: Sequence[dict]) -> dict | None:
    """The smallest button-like element on the screen around `el`'s centre."""
    try:
        cx, cy = el["x"] + el["w"] / 2, el["y"] + el["h"] / 2
    except (KeyError, TypeError):
        return None
    best = None
    for e in screen:
        if not isinstance(e, dict) or e is el or _kind(e) not in ("press", "nav"):
            continue
        try:
            inside = e["x"] <= cx < e["x"] + e["w"] and e["y"] <= cy < e["y"] + e["h"]
            area = e["w"] * e["h"]
        except (KeyError, TypeError):
            continue
        if inside and (best is None or area < best[0]):
            best = (area, e)
    return best[1] if best else None

def secure_field(el: object) -> bool:
    """A password field, on any platform."""
    if not isinstance(el, dict):
        return False
    role = f"{el.get('role') or ''} {el.get('subrole') or ''}".lower()
    return any(k in role for k in SECURE_ROLES) or el.get("secure") is True

TEXT_FIELD_ROLES = {
    "AXTextField",
    "AXTextArea",
    "AXSearchField",
    "AXComboBox",
    "AXSecureTextField",
    "field",
    "combobox",
    "password",
}

def text_field(el: object) -> bool:
    """A field that takes typed text (a password field included)."""
    return isinstance(el, dict) and (el.get("role") in TEXT_FIELD_ROLES or secure_field(el))

def always_ask_target(el: object, screen: Sequence[dict] = (), context: str = "", weak: bool = False) -> str:
    """Why acting on element `el` always asks, or "". `screen`: the other
    elements on the screen (this turn's table), `context`: the task; either
    can make a weak name ask. `weak`: count weak names without them (the
    brain's first look, before the gate has the task)."""
    if not isinstance(el, dict):
        return ""
    if secure_field(el):
        return f"credentials: {element_describe(el)} is a password field"
    kind = _kind(el)
    names, masks = _named(el, kind)
    strong: set[str] | None = None

    def counts(cat: str, *texts: str) -> bool:
        # A weak name counts when the screen, the dialog or the task names
        # the same category without one.
        nonlocal strong
        if weak or any(always_ask_category(t, *masks, _WEAK) for t in texts):
            return True
        if strong is None:
            strong = _strong_categories([e for e in screen if e is not el])
        return cat in strong or _says(element_dialog(el), cat) or _says(context, cat)

    for n in names:
        if (cat := always_ask_category(n, *masks)) and counts(cat, n):
            return f"{cat}: {element_describe(el)}"
    if kind == "text" and screen and (box := _container(el, screen)) is not None:
        # Text inside a button: a click on it presses the button.
        if why := always_ask_target(box, (), context, weak):
            return why
    # A button in a sign-in, signing or payment dialog ("Confirm payment of
    # $40"), unless it backs out (Cancel) or leaves it as it is (Later, Got
    # it, Next), or the dialog is a settings pane.
    dialog = element_dialog(el)
    name = element_name(el)
    if (
        dialog
        and kind != "cell"
        and not BACKS_OUT.match(name)
        and not _DIALOG_PASSES.match(name.strip())
        and not _DIALOG_SETTINGS.search(dialog)
        and (cat := always_ask_category(dialog))
        and counts(cat, dialog)
    ):
        return f"{cat}: {element_describe(el)} in dialog {quote(dialog[:80])}"
    return ""
