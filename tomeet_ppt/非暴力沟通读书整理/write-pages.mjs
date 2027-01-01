export default async ({ slidep, fs }) => {
  const deck = await slidep.open('非暴力沟通读书整理.pptx');
  const names = ['18.slide', '19.slide', '20.slide'];
  for (const name of names) {
    const { pageIndex, slideCount } = await deck.page.append({
      dslFile: 'slides/' + name,
    });
    const receipt = JSON.stringify({ source: name, pageIndex, slideCount });
    fs.appendFileSync('write-progress.jsonl', receipt + '\n');
    console.log(receipt);
  }
};
