import 'package:flutter/material.dart';

class ChatScreen extends StatefulWidget {
  const ChatScreen({super.key});

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  final List<String> messages = [];
  final controller = TextEditingController();

  void sendMessage() {
    if(controller.text.isEmpty) {
      return;
    }

    setState(() {
      messages.add(controller.text);
    });

    controller.clear();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text("John")
      ),
      body: Column(
        children: [
          Expanded(
            child: ListView.builder(
              itemCount: messages.length,
              itemBuilder: (context, index) {
                return ListTile(
                  title: Text(messages[index])
                );
              }
            )
          ),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: controller,
                  decoration: const InputDecoration(
                    hintText: "Message..."
                  )
                )
              ),
              IconButton(
                icon: const Icon(Icons.send),
                onPressed: sendMessage
              )
            ]
          )
        ]
      )
    );
  }
}