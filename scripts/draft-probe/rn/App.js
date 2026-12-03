import { useState } from 'react';
import { SafeAreaView, TextInput } from 'react-native';

// A controlled TextInput for the draft probe: its value lives in React state
// and is written back on every change, and each change is logged to the
// probe's page server.
const log = (entry) =>
  fetch('http://127.0.0.1:8765/log', { method: 'POST', body: JSON.stringify({ ...entry, page: 'rn', t: Date.now(), source: 'page' }) }).catch(() => {});

export default function App() {
  const [text, setText] = useState('Hi ');
  const [selection, setSelection] = useState(null);
  return (
    <SafeAreaView style={{ flex: 1, padding: 16 }}>
      <TextInput
        autoFocus
        multiline
        style={{ borderWidth: 1, height: 120, fontSize: 20, marginTop: 40 }}
        value={text}
        onChangeText={(value) => { setText(value); log({ text: value, selected: selection, reason: 'change' }); }}
        onSelectionChange={({ nativeEvent }) => {
          const s = [nativeEvent.selection.start, nativeEvent.selection.end - nativeEvent.selection.start];
          setSelection(s);
          log({ text, selected: s, reason: 'selection' });
        }}
      />
    </SafeAreaView>
  );
}
