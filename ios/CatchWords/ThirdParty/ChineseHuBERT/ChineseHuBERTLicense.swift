//  chinese-hubert-base (https://huggingface.co/TencentGameMate/chinese-hubert-base, by TencentGameMate; more in
//  https://github.com/TencentGameMate/chinese_speech_pretrain), released under the MIT License (its model card:
//  "license: mit"). Cut after layer 10 and converted for CatchWords (Resources/Pronunciation/ChineseHuBERT10.mlpackage,
//  built in CI by .github/actions/hubert-ear with tools/pronunciation-lab/build_hubert_coreml.py; only in test builds
//  for now). The model was pre-trained on WenetSpeech, whose own terms limit the audio to non-commercial use: decided
//  with the owner before any public release.
//
//  MIT License
//
//  Permission is hereby granted, free of charge, to any person obtaining a copy
//  of this software and associated documentation files (the "Software"), to deal
//  in the Software without restriction, including without limitation the rights
//  to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
//  copies of the Software, and to permit persons to whom the Software is
//  furnished to do so, subject to the following conditions:
//
//  The above copyright notice and this permission notice shall be included in all
//  copies or substantial portions of the Software.
//
//  THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
//  IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
//  FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
//  AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
//  LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
//  OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
//  SOFTWARE.
//
nonisolated enum ChineseHuBERTLicense {
    static let name = "chinese-hubert-base"
    static let url = "https://huggingface.co/TencentGameMate/chinese-hubert-base"
    static let license = "MIT"
}
