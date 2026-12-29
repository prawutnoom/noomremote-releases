import 'package:flutter/material.dart';

const mint = Color(0xFF3DD6A5);
const onMint = Color(0xFF0B1512);
const card = Color(0xFF1B1D20);
const secondary = Color(0xFF212428);
const text = Color(0xFFF0F2F4);
const muted = Color(0xFF9AA0A6);
const offline = Color(0xFF6B7178);

const computers = [
  ('Gaming PC', 'ออนไลน์  ·  3 ms  ·  2 จอ', true),
  ('Office PC', 'ออนไลน์  ·  12 ms  ·  3 จอ', true),
  ('โน้ตบุ๊กที่บ้าน', 'ออฟไลน์', false),
];

void main() => runApp(MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: false,
        brightness: Brightness.dark,
        fontFamily: 'Leelawadee UI',
        scaffoldBackgroundColor: const Color(0xFF121315),
        splashFactory: NoSplash.splashFactory,
      ),
      home: const Scaffold(body: Page()),
    ));

class Page extends StatelessWidget {
  const Page({super.key});

  @override
  Widget build(BuildContext context) => ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Row(children: [
            const Expanded(
                child: Text('คอมพิวเตอร์ของฉัน',
                    style: TextStyle(fontSize: 19, color: text))),
            SizedBox(
                width: 150,
                child: button('เพิ่มคอมพิวเตอร์', mint, onMint,
                    const Color(0xFF63E6BE))),
          ]),
          const SizedBox(height: 12),
          for (final (name, status, online) in computers)
            Container(
              margin: const EdgeInsets.only(bottom: 12),
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                  color: card, borderRadius: BorderRadius.circular(8)),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(name, style: const TextStyle(fontSize: 16, color: text)),
                  const SizedBox(height: 6),
                  Row(children: [
                    Icon(Icons.circle, size: 9, color: online ? mint : offline),
                    const SizedBox(width: 8),
                    Text(status,
                        style: const TextStyle(fontSize: 13, color: muted)),
                  ]),
                  if (online) ...[
                    const SizedBox(height: 10),
                    Row(children: [
                      Expanded(
                          child: button('เชื่อมต่อ', mint, onMint,
                              const Color(0xFF63E6BE))),
                      const SizedBox(width: 8),
                      Expanded(
                          child: button('ส่งไฟล์', secondary, text,
                              const Color(0xFF2C2F33))),
                    ]),
                  ],
                ],
              ),
            ),
        ],
      );

  Widget button(String label, Color back, Color front, Color hover) => SizedBox(
        height: 34,
        child: TextButton(
          onPressed: () {},
          style: ButtonStyle(
            backgroundColor: MaterialStateProperty.resolveWith((states) =>
                states.contains(MaterialState.hovered) ? hover : back),
            foregroundColor: MaterialStatePropertyAll(front),
            shape: MaterialStatePropertyAll(RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(6))),
          ),
          child: Text(label, style: const TextStyle(fontSize: 13)),
        ),
      );
}
