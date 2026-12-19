# Disclaimer

1. **"As is".** The code is provided without warranty of any kind, express or implied, including
   but not limited to warranties of operability, safety, accuracy, fitness for a particular purpose
   and freedom from defects.
2. **Own work.** The driver was developed from the authors' own observations. All data it relies
   on was obtained legitimately from open sources; the protocol description is published at
   https://github.com/russoturisto2026-create/apex-trucare-III-protocol. The algorithms and the
   source code of the Apex pump driver are the authors' own development.
3. **Limitation of liability.** To the maximum extent permitted by applicable law, the authors and
   contributors shall not be liable for any damage, direct or indirect, including harm to health or
   life, arising from the use of, or the inability to use, this code.
4. **Independence.** This is an independent, unofficial project. It is not affiliated with, endorsed
   by, or supported by Wuxi Apex Medical Co., Ltd., Erwin LLC (the pump's distributor in Russia), the
   manufacturer's app or closed-loop programme, the Trio or Nightscout projects, or the maintainers of
   the upstream project it forked from. The pump's name and model are used only to identify the device
   this code is meant to talk to.
5. **No manufacturer specification.** The protocol description this driver builds on comes from
   independent observation of the pump's Bluetooth traffic and publicly published community research.
   It is not a manufacturer specification, and it is not the result of an agreement with the
   manufacturer. Firmware changes can make an observed behaviour misleading; a driver built on it can
   misinterpret a response from a firmware version it was not tested against. Field evidence is
   limited to the firmware and protocol versions named in `Docs/status.md`.
6. **Not a medical device; closed-loop risk.** This software is not a medical device and has not been
   reviewed, cleared, or approved by any regulator. Automated insulin delivery can cause severe
   hypoglycaemia or diabetic ketoacidosis if it misbehaves. Do not rely on it as the only means of
   insulin delivery, and do not treat it as a replacement for the pump's own alarms or the
   manufacturer's app.
7. **Your responsibility.** You are responsible for complying with the laws and regulations that apply
   to you and for the terms under which your pump was supplied. Nothing in this repository asks anyone
   to break them or to act against the manufacturer's or distributor's instructions. No warranty of
   legality, availability, or fitness for a particular use is given; the software licence is in
   `LICENSE`.

## Why this project exists

Apex TruCare III is one of the few tube pumps available and approved in Russia, and it uses
Medtronic-compatible infusion sets. For many people there it is the realistic way into
open-source automated insulin delivery. The manufacturer's own app and its closed-loop programme
are separate products with their own regulatory path; this project does not replace them and does
not claim to be sanctioned by them. It exists so that people who choose to run an independent
driver on their own pump can do so with honest documentation of what has been tested and what has
not.

---

# Отказ от ответственности

1. **«Как есть».** Код предоставляется без каких-либо гарантий, явных или подразумеваемых, включая,
   но не ограничиваясь, гарантии работоспособности, безопасности, точности, пригодности для
   какой-либо цели и отсутствия ошибок.
2. **Собственная разработка.** Драйвер разработан на основе собственных наблюдений авторов. Все
   данные, на которые он опирается, получены легитимно из открытых источников; описание протокола
   опубликовано по адресу https://github.com/russoturisto2026-create/apex-trucare-III-protocol.
   Алгоритмы и программный код драйвера помпы Apex — собственная разработка авторов.
3. **Ограничение ответственности.** В максимальной степени, допускаемой применимым правом, авторы и
   участники не несут ответственности за какой-либо вред, прямой или косвенный, включая вред
   здоровью и жизни, возникший из использования или невозможности использования этого кода.
4. **Независимость.** Это независимый, неофициальный проект. Он не связан с Wuxi Apex Medical Co.,
   Ltd., Erwin LLC (дистрибьютором помпы в России), официальным приложением производителя и его
   программой замкнутого контура, проектами Trio и Nightscout или сопровождающими исходного проекта,
   от которого сделан форк, и не одобрен ими. Название и модель помпы используются только для
   обозначения устройства, с которым работает этот код.
5. **Нет спецификации производителя.** Описание протокола, на котором основан драйвер, получено из
   независимых наблюдений за Bluetooth-трафиком помпы и опубликованных сообществом исследований.
   Это не спецификация производителя и не результат договорённости с ним. Изменения прошивки могут
   сделать наблюдаемое поведение обманчивым; драйвер может неверно истолковать ответ версии
   прошивки, на которой его не проверяли. Полевые данные ограничены версиями прошивки и протокола,
   указанными в `Docs/status.md`.
6. **Не медицинское изделие; риск замкнутого контура.** Это программное обеспечение не является
   медицинским изделием и не проходило проверку или одобрение какого-либо регулятора. Автоматическое
   введение инсулина при сбое может вызвать тяжёлую гипогликемию или диабетический кетоацидоз. Не
   полагайтесь на него как на единственный способ введения инсулина и не считайте его заменой
   собственным сигнализациям помпы или приложению производителя.
7. **Ваша ответственность.** Вы сами отвечаете за соблюдение применимых к вам законов и требований, а
   также условий, на которых вам была поставлена помпа. Ничто в этом репозитории не призывает
   нарушать их или действовать вопреки указаниям производителя или дистрибьютора. Гарантий
   законности, доступности или пригодности для конкретной цели не даётся; лицензия — в `LICENSE`.

## Зачем этот проект существует

Apex TruCare III — одна из немногих трубочных помп, доступных и одобренных в России, совместимая с
расходными материалами Medtronic. Для многих людей там это реальный путь к открытому автоматическому
введению инсулина. Собственное приложение производителя и его программа замкнутого контура — отдельные
продукты со своим регуляторным путём; этот проект их не заменяет и не заявляет о своей санкции.
Он существует для тех, кто сознательно запускает независимый драйвер на своей помпе, — с честной
документацией того, что проверено, а что нет.
